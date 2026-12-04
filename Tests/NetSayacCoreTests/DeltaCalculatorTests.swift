import Foundation
import Testing
@testable import NetSayacCore

@Suite("DeltaCalculator & Interface Classification Tests")
struct DeltaCalculatorTests {
    private func makeInterface(
        name: String,
        type: InterfaceHardwareType,
        bytesIn: UInt64,
        bytesOut: UInt64,
        external: Bool
    ) -> InterfaceSnapshot {
        InterfaceSnapshot(
            name: name,
            displayName: name,
            hardwareType: type,
            bytesIn: bytesIn,
            bytesOut: bytesOut,
            isUp: true,
            isRunning: true,
            isExternalDefault: external
        )
    }

    @Test("First launch sets baseline with zero delta so historical pre-install uptime bytes are not counted")
    func firstLaunchBaselineIsZero() {
        let en0 = makeInterface(name: "en0", type: .wifi, bytesIn: 5_000_000_000, bytesOut: 1_000_000_000, external: true)
        let (delta, checkpoints) = DeltaCalculator.computeDelta(
            snapshots: [en0],
            previousCheckpoints: [:],
            currentBootTimeSec: 1_700_000_000,
            settings: .default
        )

        #expect(delta.bytesIn == 0)
        #expect(delta.bytesOut == 0)
        #expect(delta.didDetectReboot == false)
        #expect(checkpoints["en0"]?.lastBytesIn == 5_000_000_000)
        #expect(checkpoints["en0"]?.lastBytesOut == 1_000_000_000)
    }

    @Test("Normal 64-bit monotonic increment computes exact delta beyond 4 GB boundary")
    func normalIncrementBeyond4GB() {
        let initialIn: UInt64 = 4_294_967_290 // 5 bytes below 32-bit UInt32.max
        let nextIn: UInt64 = 4_294_967_290 + 1_500_000_000 // crosses 4 GB cleanly in 64-bit!
        let prev = [
            "en0": InterfaceCheckpoint(
                interfaceName: "en0",
                lastBytesIn: initialIn,
                lastBytesOut: 200_000,
                bootTimeSec: 1_700_000_000,
                updatedAt: Date()
            )
        ]
        let en0 = makeInterface(name: "en0", type: .wifi, bytesIn: nextIn, bytesOut: 500_000, external: true)

        let (delta, updated) = DeltaCalculator.computeDelta(
            snapshots: [en0],
            previousCheckpoints: prev,
            currentBootTimeSec: 1_700_000_002, // 2s NTP drift within 10s tolerance
            settings: .default
        )

        #expect(delta.bytesIn == 1_500_000_000)
        #expect(delta.bytesOut == 300_000)
        #expect(delta.didDetectReboot == false)
        #expect(updated["en0"]?.lastBytesIn == nextIn)
    }

    @Test("macOS reboot is detected via kern.boottime and captures early-boot bytes without loss")
    func rebootDetectionCapturesEarlyBootTraffic() {
        let prev = [
            "en0": InterfaceCheckpoint(
                interfaceName: "en0",
                lastBytesIn: 12_000_000_000,
                lastBytesOut: 2_000_000_000,
                bootTimeSec: 1_700_000_000,
                updatedAt: Date()
            )
        ]
        // After reboot, boot time advanced by 3600s and counters restarted from 0 -> now at 15 MB / 3 MB
        let en0 = makeInterface(name: "en0", type: .wifi, bytesIn: 15_000_000, bytesOut: 3_000_000, external: true)

        let (delta, updated) = DeltaCalculator.computeDelta(
            snapshots: [en0],
            previousCheckpoints: prev,
            currentBootTimeSec: 1_700_003_600,
            settings: .default
        )

        #expect(delta.didDetectReboot == true)
        #expect(delta.bytesIn == 15_000_000)
        #expect(delta.bytesOut == 3_000_000)
        #expect(updated["en0"]?.bootTimeSec == 1_700_003_600)
    }

    @Test("Same-boot NIC driver reset (current < previous) captures post-reset traffic without underflow")
    func sameBootNicDriverReset() {
        let prev = [
            "en0": InterfaceCheckpoint(
                interfaceName: "en0",
                lastBytesIn: 8_000_000_000,
                lastBytesOut: 1_500_000_000,
                bootTimeSec: 1_700_000_000,
                updatedAt: Date()
            )
        ]
        // Same boot session, but Wi-Fi/USB NIC reset counters to 0 and then transferred 4 MB / 1 MB
        let en0 = makeInterface(name: "en0", type: .wifi, bytesIn: 4_000_000, bytesOut: 1_000_000, external: true)

        let (delta, updated) = DeltaCalculator.computeDelta(
            snapshots: [en0],
            previousCheckpoints: prev,
            currentBootTimeSec: 1_700_000_000,
            settings: .default
        )

        #expect(delta.didDetectReboot == false)
        #expect(delta.bytesIn == 4_000_000)
        #expect(delta.bytesOut == 1_000_000)
        #expect(updated["en0"]?.lastBytesIn == 4_000_000)
    }

    @Test("VPN (utun0), Loopback (lo0), and AirDrop (awdl0) are excluded by default to prevent double counting")
    func vpnLoopbackAwdlExcludedByDefault() {
        let prev: [String: InterfaceCheckpoint] = [
            "en0": InterfaceCheckpoint(interfaceName: "en0", lastBytesIn: 1000, lastBytesOut: 500, bootTimeSec: 100, updatedAt: Date()),
            "utun0": InterfaceCheckpoint(interfaceName: "utun0", lastBytesIn: 1000, lastBytesOut: 500, bootTimeSec: 100, updatedAt: Date()),
            "lo0": InterfaceCheckpoint(interfaceName: "lo0", lastBytesIn: 1000, lastBytesOut: 500, bootTimeSec: 100, updatedAt: Date()),
            "awdl0": InterfaceCheckpoint(interfaceName: "awdl0", lastBytesIn: 1000, lastBytesOut: 500, bootTimeSec: 100, updatedAt: Date())
        ]

        let snapshots = [
            makeInterface(name: "en0", type: .wifi, bytesIn: 2000, bytesOut: 800, external: true),
            makeInterface(name: "utun0", type: .vpn, bytesIn: 2000, bytesOut: 800, external: false),
            makeInterface(name: "lo0", type: .loopback, bytesIn: 999_999, bytesOut: 999_999, external: false),
            makeInterface(name: "awdl0", type: .peerToPeer, bytesIn: 500_000, bytesOut: 500_000, external: false)
        ]

        let (delta, _) = DeltaCalculator.computeDelta(
            snapshots: snapshots,
            previousCheckpoints: prev,
            currentBootTimeSec: 100,
            settings: .default
        )

        // Only en0 delta should be counted (1000 in, 300 out)
        #expect(delta.bytesIn == 1000)
        #expect(delta.bytesOut == 300)
        #expect(delta.perInterface.count == 1)
        #expect(delta.perInterface["en0"]?.bytesIn == 1000)
    }

    @Test("KernelInterfaceReader classifies macOS interfaces accurately")
    func interfaceClassification() {
        #expect(KernelInterfaceReader.classifyInterface(name: "lo0", scType: nil, scDisplayName: nil, isLoopbackFlag: true) == (.loopback, false))
        #expect(KernelInterfaceReader.classifyInterface(name: "awdl0", scType: nil, scDisplayName: nil, isLoopbackFlag: false) == (.peerToPeer, false))
        #expect(KernelInterfaceReader.classifyInterface(name: "utun3", scType: nil, scDisplayName: nil, isLoopbackFlag: false) == (.vpn, false))
        #expect(KernelInterfaceReader.classifyInterface(name: "bridge0", scType: "Bridge", scDisplayName: "Thunderbolt Bridge", isLoopbackFlag: false) == (.bridgeOrVirtual, false))
        #expect(KernelInterfaceReader.classifyInterface(name: "en0", scType: "IEEE80211", scDisplayName: "Wi-Fi", isLoopbackFlag: false) == (.wifi, true))
        #expect(KernelInterfaceReader.classifyInterface(name: "en5", scType: "Ethernet", scDisplayName: "iPhone USB", isLoopbackFlag: false) == (.cellular, true))
    }

    @Test("Live macOS kernel sysctl(NET_RT_IFLIST2) reader returns 64-bit interface counters and boot time")
    func liveKernelReaderSmokeTest() {
        let reader = KernelInterfaceReader()
        let bootTime = reader.readSystemBootTime()
        #expect(bootTime > 1_600_000_000)

        let snapshots = reader.readInterfaceSnapshots()
        #expect(!snapshots.isEmpty)

        // lo0 must exist and be excluded by default
        let lo0 = snapshots.first { $0.name == "lo0" }
        #expect(lo0 != nil)
        #expect(lo0?.isExternalDefault == false)

        // en0 (Wi-Fi on MacBook Air) must exist and be tracked by default
        let en0 = snapshots.first { $0.name == "en0" }
        #expect(en0 != nil)
        #expect(en0?.isExternalDefault == true)
    }
}
