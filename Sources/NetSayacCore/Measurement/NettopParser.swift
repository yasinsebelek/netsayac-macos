import Foundation

/// A single parsed process row from `nettop -P -x -n -L 0 -J bytes_in,bytes_out`.
public struct NettopSampleRow: Equatable, Hashable, Sendable {
    public let processName: String
    public let pid: Int32
    public let bytesIn: UInt64
    public let bytesOut: UInt64

    public init(processName: String, pid: Int32, bytesIn: UInt64, bytesOut: UInt64) {
        self.processName = processName
        self.pid = pid
        self.bytesIn = bytesIn
        self.bytesOut = bytesOut
    }
}

/// Delta emitted for a single process between two consecutive `nettop` samples.
public struct ProcessTrafficDelta: Equatable, Sendable {
    public let processName: String
    public let pid: Int32
    public let bytesIn: UInt64
    public let bytesOut: UInt64

    public init(processName: String, pid: Int32, bytesIn: UInt64, bytesOut: UInt64) {
        self.processName = processName
        self.pid = pid
        self.bytesIn = bytesIn
        self.bytesOut = bytesOut
    }
}

public enum NettopParser {
    /// Returns `true` if `line` is a `nettop` CSV sample header row (e.g. `,bytes_in,bytes_out,`).
    public static func isHeaderLine(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.contains("bytes_in") && trimmed.contains("bytes_out")
    }

    /// Parses one CSV line emitted by `nettop -P -x -n -J bytes_in,bytes_out`.
    /// Example line: `ChatGPT Classic.1241,150736,2721376,`
    /// Parses from the right so process names containing spaces, dots, or commas are handled safely.
    public static func parseLine(_ line: String) -> NettopSampleRow? {
        var trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isHeaderLine(trimmed) else { return nil }

        // Remove trailing comma produced by nettop CSV mode
        if trimmed.hasSuffix(",") {
            trimmed.removeLast()
        }

        // Split last two comma-separated numeric fields from the right
        guard let lastComma = trimmed.lastIndex(of: ",") else { return nil }
        let outStr = trimmed[trimmed.index(after: lastComma)...].trimmingCharacters(in: .whitespaces)
        let beforeOut = trimmed[..<lastComma]

        guard let secondLastComma = beforeOut.lastIndex(of: ",") else { return nil }
        let inStr = beforeOut[beforeOut.index(after: secondLastComma)...].trimmingCharacters(in: .whitespaces)
        let processField = String(beforeOut[..<secondLastComma]).trimmingCharacters(in: .whitespaces)

        guard let bytesIn = UInt64(inStr),
              let bytesOut = UInt64(outStr),
              !processField.isEmpty else {
            return nil
        }

        // Separate `<ProcessName>.<PID>` on the LAST dot
        guard let lastDot = processField.lastIndex(of: ".") else { return nil }
        let pidStr = processField[processField.index(after: lastDot)...]
        let nameStr = String(processField[..<lastDot]).trimmingCharacters(in: .whitespaces)

        guard let pid = Int32(pidStr), !nameStr.isEmpty else { return nil }

        return NettopSampleRow(
            processName: nameStr,
            pid: pid,
            bytesIn: bytesIn,
            bytesOut: bytesOut
        )
    }

    /// Maps well-known macOS system daemons and helper names to clean, readable labels.
    public static func friendlyName(for rawProcessName: String) -> (appKey: String, displayName: String) {
        let trimmed = rawProcessName.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()

        // Strip common Chromium/Electron/WebKit helper suffixes so helper traffic groups with parent app
        let helperSuffixes = [
            " Helper (Renderer)",
            " Helper (Network)",
            " Helper (GPU)",
            " Helper (Plugin)",
            " Helper",
            " Networking"
        ]
        for suffix in helperSuffixes {
            if trimmed.hasSuffix(suffix) {
                let base = String(trimmed.dropLast(suffix.count)).trimmingCharacters(in: .whitespaces)
                if !base.isEmpty {
                    return ("app:\(base.lowercased())", base)
                }
            }
        }

        // Well-known macOS system services
        let knownMap: [String: (String, String)] = [
            "com.apple.webkit.networking": ("sys:safari-webkit", "Safari / WebKit"),
            "com.apple.webkit": ("sys:safari-webkit", "Safari / WebKit"),
            "safari": ("app:safari", "Safari"),
            "cloudd": ("sys:icloud", "iCloud (cloudd)"),
            "bird": ("sys:icloud-drive", "iCloud Drive"),
            "cloudphotod": ("sys:icloud-photos", "iCloud Fotoğraflar"),
            "nsurlsessiond": ("sys:nsurlsessiond", "macOS Arka Plan İndirmeleri"),
            "softwareupdated": ("sys:softwareupdate", "macOS Yazılım Güncelleme"),
            "mobileassetd": ("sys:mobileassetd", "macOS Sistem Varlıkları"),
            "appstored": ("sys:appstore", "App Store"),
            "apsd": ("sys:apsd", "Apple Bildirim Servisi"),
            "mdnsresponder": ("sys:dns", "DNS / Ağ Çözümleyici"),
            "trustd": ("sys:trustd", "Sertifika Doğrulama (trustd)"),
            "identityservicesd": ("sys:ids", "iMessage / FaceTime Servisi"),
            "imagent": ("sys:imessage", "Mesajlar (iMessage)"),
            "mail": ("app:mail", "Mail"),
            "music": ("app:music", "Apple Music"),
            "tv": ("app:tv", "Apple TV"),
            "podcasts": ("app:podcasts", "Podcasts"),
            "timed": ("sys:timed", "Saat Senkronizasyonu"),
            "rtcreportingd": ("sys:rtcreportingd", "Apple Medya Raporlama"),
            "netbiosd": ("sys:netbiosd", "Yerel Ağ Paylaşımı (NetBIOS)")
        ]

        if let mapped = knownMap[lower] {
            return mapped
        }

        // Handle truncated nettop process names (nettop sometimes truncates long names at ~15-24 chars)
        if lower.hasPrefix("com.apple.webki") {
            return ("sys:safari-webkit", "Safari / WebKit")
        }
        if lower.hasPrefix("google chrome") {
            return ("app:google chrome", "Google Chrome")
        }

        return ("proc:\(lower)", trimmed)
    }
}

/// Stateful delta tracker for consecutive `nettop` cumulative samples.
/// - Sample #1 establishes baseline (returns no deltas so historical socket totals aren't added).
/// - Sample #2+ emits exact deltas for existing and newly started processes.
public final class NettopDeltaTracker: @unchecked Sendable {
    private struct ProcessKey: Hashable {
        let pid: Int32
        let processName: String
    }

    private var isBaselineEstablished = false
    private var previousCounters: [ProcessKey: (bytesIn: UInt64, bytesOut: UInt64)] = [:]

    public init() {}

    public func reset() {
        isBaselineEstablished = false
        previousCounters.removeAll()
    }

    /// Processes a completed batch of `NettopSampleRow`s from one `nettop` tick and returns non-zero deltas.
    public func ingestBatch(_ rows: [NettopSampleRow]) -> [ProcessTrafficDelta] {
        var nextCounters: [ProcessKey: (bytesIn: UInt64, bytesOut: UInt64)] = [:]
        nextCounters.reserveCapacity(rows.count)

        // Merge duplicate keys if nettop ever emits them in the same batch
        for row in rows {
            let key = ProcessKey(pid: row.pid, processName: row.processName)
            if let existing = nextCounters[key] {
                nextCounters[key] = (max(existing.bytesIn, row.bytesIn), max(existing.bytesOut, row.bytesOut))
            } else {
                nextCounters[key] = (row.bytesIn, row.bytesOut)
            }
        }

        guard isBaselineEstablished else {
            isBaselineEstablished = true
            previousCounters = nextCounters
            return []
        }

        var deltas: [ProcessTrafficDelta] = []

        for (key, current) in nextCounters {
            let deltaIn: UInt64
            let deltaOut: UInt64

            if let prev = previousCounters[key] {
                deltaIn = current.bytesIn >= prev.bytesIn ? current.bytesIn - prev.bytesIn : current.bytesIn
                deltaOut = current.bytesOut >= prev.bytesOut ? current.bytesOut - prev.bytesOut : current.bytesOut
            } else {
                // Brand new process/socket observed after baseline
                deltaIn = current.bytesIn
                deltaOut = current.bytesOut
            }

            if deltaIn > 0 || deltaOut > 0 {
                deltas.append(
                    ProcessTrafficDelta(
                        processName: key.processName,
                        pid: key.pid,
                        bytesIn: deltaIn,
                        bytesOut: deltaOut
                    )
                )
            }
        }

        previousCounters = nextCounters
        return deltas
    }
}
