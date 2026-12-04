import Darwin
import Foundation
import SystemConfiguration

/// Protocol for reading network interface snapshots and boot time (enables deterministic unit testing).
public protocol NetworkInterfaceProviding: Sendable {
    func readInterfaceSnapshots() -> [InterfaceSnapshot]
    func readSystemBootTime() -> Int64
}

/// Reads exact 64-bit byte counters directly from the macOS XNU kernel via `sysctl(NET_RT_IFLIST2)`.
/// Unlike `getifaddrs()` (which uses 32-bit `if_data` and wraps around at 4 GB),
/// `NET_RT_IFLIST2` returns `if_msghdr2` with 64-bit `if_data64` counters (`ifi_ibytes`, `ifi_obytes`).
public final class KernelInterfaceReader: NetworkInterfaceProviding, @unchecked Sendable {
    private static let excludedPrefixes: [String] = [
        "lo",      // Loopback (localhost 127.0.0.1 / ::1)
        "awdl",    // Apple Wireless Direct Link (AirDrop, AirPlay P2P)
        "llw",     // Low-latency WLAN (Continuity, Sidecar)
        "ap",      // Wi-Fi Access Point / Personal Hotspot local virtual IF
        "nan",     // Neighbor Awareness Networking
        "utun",    // VPN / iCloud Private Relay / Back-to-My-Mac tunnels (already counted on physical NIC)
        "ipsec",   // IPSec VPN tunnel (already counted on physical NIC)
        "ppp",     // PPP tunnel
        "bridge",  // Thunderbolt / VM bridge
        "anpi",    // Apple Network Private Interface
        "gif",     // Generic tunnel
        "stf",     // 6to4 tunnel
        "vmenet",  // Virtualization.framework VM NIC
        "feth",    // Fake Ethernet
        "XHC",     // USB packet capture
        "pktap",   // Packet tap
        "iptap"    // IP tap
    ]

    private let cacheLock = NSLock()
    private var cachedSCMetadata: [String: SCMetadata] = [:]
    private var lastSCMetadataRefresh: TimeInterval = 0
    private let scMetadataTTL: TimeInterval = 60.0

    public init() {}

    /// Reads the macOS boot timestamp (`kern.boottime`) in seconds since epoch.
    public func readSystemBootTime() -> Int64 {
        var tv = timeval()
        var size = MemoryLayout<timeval>.stride
        var mib: [Int32] = [CTL_KERN, KERN_BOOTTIME]
        let result = sysctl(&mib, 2, &tv, &size, nil, 0)
        guard result == 0 else { return 0 }
        return Int64(tv.tv_sec)
    }

    /// Reads all active/known network interfaces with exact 64-bit RX/TX byte totals from XNU kernel.
    public func readInterfaceSnapshots() -> [InterfaceSnapshot] {
        let scMetadata = cachedSystemConfigurationInterfaces()

        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var length: size_t = 0
        guard sysctl(&mib, 6, nil, &length, nil, 0) == 0, length > 0 else {
            return []
        }

        var buffer = [UInt8](repeating: 0, count: length)
        guard sysctl(&mib, 6, &buffer, &length, nil, 0) == 0 else {
            return []
        }

        var snapshots: [InterfaceSnapshot] = []
        var seenNames = Set<String>()

        buffer.withUnsafeBytes { rawBuffer in
            guard let basePtr = rawBuffer.baseAddress else { return }
            var offset = 0

            while offset + MemoryLayout<if_msghdr>.size <= length {
                let headerPtr = basePtr.advanced(by: offset)
                let ifm = headerPtr.loadUnaligned(as: if_msghdr.self)
                let msgLen = Int(ifm.ifm_msglen)
                guard msgLen > 0, offset + msgLen <= length else { break }

                if Int32(ifm.ifm_type) == RTM_IFINFO2 && msgLen >= MemoryLayout<if_msghdr2>.size {
                    let ifm2 = headerPtr.loadUnaligned(as: if_msghdr2.self)
                    var nameBuf = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
                    if let cName = if_indextoname(UInt32(ifm2.ifm_index), &nameBuf) {
                        let name = String(cString: cName)
                        if !seenNames.contains(name) {
                            seenNames.insert(name)
                            let flags = Int32(ifm2.ifm_flags)
                            let isUp = (flags & IFF_UP) != 0
                            let isRunning = (flags & IFF_RUNNING) != 0
                            let isLoopbackFlag = (flags & IFF_LOOPBACK) != 0

                            let meta = scMetadata[name]
                            let (hwType, isExternal) = Self.classifyInterface(
                                name: name,
                                scType: meta?.scType,
                                scDisplayName: meta?.displayName,
                                isLoopbackFlag: isLoopbackFlag
                            )
                            let displayName = meta?.displayName ?? Self.fallbackDisplayName(for: name, type: hwType)

                            snapshots.append(
                                InterfaceSnapshot(
                                    name: name,
                                    displayName: displayName,
                                    hardwareType: hwType,
                                    bytesIn: ifm2.ifm_data.ifi_ibytes,
                                    bytesOut: ifm2.ifm_data.ifi_obytes,
                                    isUp: isUp,
                                    isRunning: isRunning,
                                    isExternalDefault: isExternal
                                )
                            )
                        }
                    }
                }

                offset += msgLen
            }
        }

        return snapshots.sorted { lhs, rhs in
            if lhs.isExternalDefault != rhs.isExternalDefault {
                return lhs.isExternalDefault && !rhs.isExternalDefault
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    /// Pure classification helper (also unit-testable directly).
    public static func classifyInterface(
        name: String,
        scType: String?,
        scDisplayName: String?,
        isLoopbackFlag: Bool
    ) -> (InterfaceHardwareType, Bool) {
        if isLoopbackFlag || name.hasPrefix("lo") {
            return (.loopback, false)
        }
        if name.hasPrefix("awdl") || name.hasPrefix("llw") || name.hasPrefix("nan") || name.hasPrefix("ap") {
            return (.peerToPeer, false)
        }
        if name.hasPrefix("utun") || name.hasPrefix("ipsec") || name.hasPrefix("ppp") {
            return (.vpn, false)
        }
        if name.hasPrefix("bridge") || name.hasPrefix("anpi") || name.hasPrefix("gif")
            || name.hasPrefix("stf") || name.hasPrefix("vmenet") || name.hasPrefix("feth")
            || name.hasPrefix("XHC") || name.hasPrefix("pktap") || name.hasPrefix("iptap") {
            return (.bridgeOrVirtual, false)
        }

        // SystemConfiguration type classification
        if let scType {
            if scType == (kSCNetworkInterfaceTypeIEEE80211 as String) {
                return (.wifi, true)
            }
            if scType == (kSCNetworkInterfaceTypeWWAN as String) {
                return (.cellular, true)
            }
            if scType == "Bridge"
                || scType == (kSCNetworkInterfaceTypeFireWire as String)
                || scType == (kSCNetworkInterfaceTypeIPSec as String)
                || scType == (kSCNetworkInterfaceTypeL2TP as String)
                || scType == (kSCNetworkInterfaceTypePPP as String) {
                return (.bridgeOrVirtual, false)
            }
            if scType == (kSCNetworkInterfaceTypeEthernet as String) {
                // Distinguish Thunderbolt peer-to-peer ports vs real Ethernet/USB adapters.
                // Note: Thunderbolt ports have 0 bytes unless actively carrying IP traffic.
                if let display = scDisplayName?.lowercased(), display.contains("iphone") || display.contains("ipad") {
                    return (.cellular, true)
                }
                return (.ethernet, true)
            }
        }

        // Fallback for dynamically hot-plugged USB-C Ethernet / iPhone USB / Cellular (`en*`, `pdp_ip*`)
        if name.hasPrefix("pdp_ip") {
            return (.cellular, true)
        }
        if name.hasPrefix("en") {
            return (.ethernet, true)
        }

        return (.other, false)
    }

    private struct SCMetadata {
        let scType: String?
        let displayName: String?
    }

    private func cachedSystemConfigurationInterfaces() -> [String: SCMetadata] {
        let now = ProcessInfo.processInfo.systemUptime
        cacheLock.lock()
        if !cachedSCMetadata.isEmpty && (now - lastSCMetadataRefresh) < scMetadataTTL {
            let copy = cachedSCMetadata
            cacheLock.unlock()
            return copy
        }
        cacheLock.unlock()

        let fresh = loadSystemConfigurationInterfaces()
        cacheLock.lock()
        cachedSCMetadata = fresh
        lastSCMetadataRefresh = now
        cacheLock.unlock()
        return fresh
    }

    private func loadSystemConfigurationInterfaces() -> [String: SCMetadata] {
        var result: [String: SCMetadata] = [:]
        guard let interfaces = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] else {
            return result
        }
        for iface in interfaces {
            guard let bsdName = SCNetworkInterfaceGetBSDName(iface) as String? else { continue }
            let scType = SCNetworkInterfaceGetInterfaceType(iface) as String?
            let displayName = SCNetworkInterfaceGetLocalizedDisplayName(iface) as String?
            result[bsdName] = SCMetadata(scType: scType, displayName: displayName)
        }
        return result
    }

    private static func fallbackDisplayName(for name: String, type: InterfaceHardwareType) -> String {
        switch type {
        case .wifi: return "Wi-Fi (\(name))"
        case .ethernet: return "Ethernet (\(name))"
        case .cellular: return "Hücresel / USB (\(name))"
        case .vpn: return "VPN Tüneli (\(name))"
        case .loopback: return "Yerel Döngü (\(name))"
        case .peerToPeer: return "AirDrop / AWDL (\(name))"
        case .bridgeOrVirtual: return "Köprü / Sanal (\(name))"
        case .other: return name
        }
    }
}
