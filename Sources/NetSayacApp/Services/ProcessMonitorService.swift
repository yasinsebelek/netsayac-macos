import AppKit
import Darwin
import Foundation
import NetSayacCore

/// Manages a lightweight background `/usr/bin/nettop` process to measure per-application
/// external network usage (Wi-Fi / Wired / Expensive) without requiring root privileges.
final class ProcessMonitorService: @unchecked Sendable {
    typealias DeltaHandler = @Sendable ([AppUsageRecord]) -> Void
    typealias StatusHandler = @Sendable (Bool, String) -> Void

    private let queue = DispatchQueue(label: "com.netsayac.processmonitor", qos: .utility)
    private let tracker = NettopDeltaTracker()
    private var process: Process?
    private var pipe: Pipe?
    private var lineBuffer = Data()
    private var currentBatch: [NettopSampleRow] = []
    private var isRunning = false
    private var restartWorkItem: DispatchWorkItem?
    private var resolvedCache: [Int32: (appKey: String, displayName: String, bundlePath: String?)] = [:]

    private let onDeltas: DeltaHandler
    private let onStatusChange: StatusHandler

    init(onDeltas: @escaping DeltaHandler, onStatusChange: @escaping StatusHandler) {
        self.onDeltas = onDeltas
        self.onStatusChange = onStatusChange
    }

    func start() {
        queue.async { [weak self] in
            guard let self, !self.isRunning else { return }
            self.isRunning = true
            self.spawnNettop()
        }
    }

    func stop() {
        queue.async { [weak self] in
            guard let self else { return }
            self.isRunning = false
            self.restartWorkItem?.cancel()
            self.restartWorkItem = nil
            self.terminateCurrentProcess()
        }
    }

    func restartAfterWake() {
        queue.async { [weak self] in
            guard let self, self.isRunning else { return }
            self.terminateCurrentProcess()
            self.tracker.reset()
            self.resolvedCache.removeAll()
            self.scheduleRestart(delay: 2.0)
        }
    }

    private func terminateCurrentProcess() {
        if let pipe = self.pipe {
            pipe.fileHandleForReading.readabilityHandler = nil
            try? pipe.fileHandleForReading.close()
            self.pipe = nil
        }
        if let proc = self.process {
            if proc.isRunning {
                proc.terminate()
            }
            self.process = nil
        }
        lineBuffer.removeAll(keepingCapacity: false)
        currentBatch.removeAll(keepingCapacity: false)
    }

    private func spawnNettop() {
        guard isRunning else { return }
        terminateCurrentProcess()
        tracker.reset()

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/nettop")
        // -P: per-process summary only
        // -x: exact byte integers (no KiB/MiB suffixes)
        // -n: disable DNS resolution (keeps CPU near 0%)
        // -c: gentle on CPU
        // -L 0: continuous CSV streaming
        // -s 10: 10-second interval for minimal Apple Silicon energy impact
        // -t wifi -t wired -t expensive: exclude loopback & AirDrop/AWDL
        proc.arguments = [
            "-P", "-x", "-n", "-c",
            "-L", "0",
            "-s", "10",
            "-J", "bytes_in,bytes_out",
            "-t", "wifi",
            "-t", "wired",
            "-t", "expensive"
        ]

        let stdoutPipe = Pipe()
        proc.standardOutput = stdoutPipe
        proc.standardError = FileHandle.nullDevice
        proc.qualityOfService = .background

        stdoutPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            guard let service = self else { return }
            service.queue.async {
                service.consumeOutputData(chunk)
            }
        }

        proc.terminationHandler = { [weak self] terminated in
            guard let service = self else { return }
            let code = terminated.terminationStatus
            service.queue.async {
                guard service.isRunning else { return }
                service.onStatusChange(false, "Uygulama izleyici yeniden başlatılıyor (kod: \(code))")
                service.scheduleRestart(delay: 5.0)
            }
        }

        do {
            try proc.run()
            self.process = proc
            self.pipe = stdoutPipe
            onStatusChange(true, "Aktif (nettop)")
        } catch {
            onStatusChange(false, "Uygulama izleyici başlatılamadı: \(error.localizedDescription)")
            scheduleRestart(delay: 10.0)
        }
    }

    private func scheduleRestart(delay: TimeInterval) {
        restartWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.spawnNettop()
        }
        restartWorkItem = item
        queue.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func consumeOutputData(_ data: Data) {
        lineBuffer.append(data)
        let newline = UInt8(ascii: "\n")

        while let nlIndex = lineBuffer.firstIndex(of: newline) {
            let lineData = lineBuffer.subdata(in: lineBuffer.startIndex..<nlIndex)
            lineBuffer.removeSubrange(lineBuffer.startIndex...nlIndex)

            guard let line = String(data: lineData, encoding: .utf8) else { continue }
            processLine(line)
        }
    }

    private func processLine(_ line: String) {
        if NettopParser.isHeaderLine(line) {
            if !currentBatch.isEmpty {
                flushBatch(currentBatch)
                currentBatch.removeAll(keepingCapacity: true)
            }
            return
        }

        if let row = NettopParser.parseLine(line) {
            currentBatch.append(row)
        }
    }

    private func flushBatch(_ batch: [NettopSampleRow]) {
        let deltas = tracker.ingestBatch(batch)
        guard !deltas.isEmpty else { return }

        // Prune only exited PIDs so active processes stay cached (avoids repeated Mach IPC)
        if resolvedCache.count > 256 {
            let activePIDs = Set(batch.map(\.pid))
            resolvedCache = resolvedCache.filter { activePIDs.contains($0.key) }
        }

        // Group resolved deltas by appKey so helper processes merge into their parent application
        var grouped: [String: (displayName: String, bundlePath: String?, bytesIn: UInt64, bytesOut: UInt64)] = [:]

        for d in deltas {
            let identity = resolveIdentity(pid: d.pid, rawProcessName: d.processName)
            if var existing = grouped[identity.appKey] {
                existing.bytesIn &+= d.bytesIn
                existing.bytesOut &+= d.bytesOut
                if existing.bundlePath == nil, let bp = identity.bundlePath {
                    existing.bundlePath = bp
                }
                grouped[identity.appKey] = existing
            } else {
                grouped[identity.appKey] = (identity.displayName, identity.bundlePath, d.bytesIn, d.bytesOut)
            }
        }

        let records = grouped.map { key, val in
            AppUsageRecord(
                appKey: key,
                displayName: val.displayName,
                bundlePath: val.bundlePath,
                bytesIn: val.bytesIn,
                bytesOut: val.bytesOut
            )
        }

        if !records.isEmpty {
            onDeltas(records)
        }
    }

    private func resolveIdentity(pid: Int32, rawProcessName: String) -> (appKey: String, displayName: String, bundlePath: String?) {
        if let cached = resolvedCache[pid] {
            return cached
        }

        // 1. Try NSRunningApplication (exact localized name & bundle for GUI apps)
        if let running = NSRunningApplication(processIdentifier: pid),
           let bundleURL = running.bundleURL {
            let name = running.localizedName ?? bundleURL.deletingPathExtension().lastPathComponent
            let key = running.bundleIdentifier ?? "app:\(name.lowercased())"
            let resolved = (key, name, Optional(bundleURL.path))
            resolvedCache[pid] = resolved
            return resolved
        }

        // 2. Try proc_pidpath to locate enclosing outer .app bundle (groups Chrome/Electron/Safari helpers)
        if let execPath = executablePathForPID(pid),
           let appBundleURL = outermostAppBundleURL(forExecutablePath: execPath) {
            let bundle = Bundle(url: appBundleURL)
            let displayName = (bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String)
                ?? appBundleURL.deletingPathExtension().lastPathComponent
            let bundleID = bundle?.bundleIdentifier ?? "app:\(displayName.lowercased())"
            let resolved = (bundleID, displayName, Optional(appBundleURL.path))
            resolvedCache[pid] = resolved
            return resolved
        }

        // 3. Friendly fallback mapping for system daemons & CLI tools
        let fallback = NettopParser.friendlyName(for: rawProcessName)
        let resolved: (String, String, String?) = (fallback.appKey, fallback.displayName, nil)
        resolvedCache[pid] = resolved
        return resolved
    }

    private func executablePathForPID(_ pid: Int32) -> String? {
        var buffer = [UInt8](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let len = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard len > 0 else { return nil }
        return String(decoding: buffer.prefix(Int(len)), as: UTF8.self)
    }

    /// Finds the outermost `.app` directory in a path (e.g. `/Applications/Google Chrome.app/.../Google Chrome Helper.app/...` -> `/Applications/Google Chrome.app`).
    private func outermostAppBundleURL(forExecutablePath path: String) -> URL? {
        let components = (path as NSString).pathComponents
        var builtPath = ""
        for comp in components {
            if comp == "/" {
                builtPath = "/"
            } else {
                builtPath = (builtPath as NSString).appendingPathComponent(comp)
            }
            if comp.hasSuffix(".app") {
                return URL(fileURLWithPath: builtPath)
            }
        }
        return nil
    }
}

/// Lightweight main-actor cache of macOS application icons.
@MainActor
final class AppIconCache {
    static let shared = AppIconCache()
    private var cache: [String: NSImage] = [:]

    func icon(for bundlePath: String?) -> NSImage {
        guard let bundlePath, !bundlePath.isEmpty,
              FileManager.default.fileExists(atPath: bundlePath) else {
            return NSImage(systemSymbolName: "network", accessibilityDescription: nil)
                ?? NSWorkspace.shared.icon(for: .application)
        }
        if let cached = cache[bundlePath] {
            return cached
        }
        let img = NSWorkspace.shared.icon(forFile: bundlePath)
        img.size = NSSize(width: 28, height: 28)
        cache[bundlePath] = img
        return img
    }
}
