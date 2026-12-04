import Foundation

public enum ByteFormatting {
    /// Converts raw bytes to Gigabytes (decimal `1000^3` or binary `1024^3`).
    public static func toGB(_ bytes: UInt64, standard: ByteUnitStandard = .decimal) -> Double {
        Double(bytes) / standard.bytesPerGigabyte
    }

    /// Formats a byte count cleanly with automatic unit scaling (B, KB, MB, GB, TB or KiB/MiB/GiB/TiB).
    public static func formatBytes(
        _ bytes: UInt64,
        standard: ByteUnitStandard = .decimal,
        fractionDigits: Int? = nil
    ) -> String {
        let base = standard.base
        let units = standard == .decimal
            ? ["B", "KB", "MB", "GB", "TB"]
            : ["B", "KiB", "MiB", "GiB", "TiB"]

        if bytes == 0 {
            return "0 B"
        }

        var value = Double(bytes)
        var unitIndex = 0
        while value >= base && unitIndex < units.count - 1 {
            value /= base
            unitIndex += 1
        }

        let digits: Int
        if let fractionDigits {
            digits = fractionDigits
        } else if unitIndex == 0 {
            digits = 0
        } else if unitIndex >= 3 {
            // GB / TB: show 2 decimals below 100, 1 decimal above
            digits = value >= 100 ? 1 : 2
        } else {
            digits = value >= 100 ? 0 : 1
        }

        return "\(formatNumber(value, fractionDigits: digits)) \(units[unitIndex])"
    }

    /// Formats byte count strictly in GB/GiB (useful for quota comparisons and Superbox/TurboBox summaries).
    public static func formatAlwaysGB(
        _ bytes: UInt64,
        standard: ByteUnitStandard = .decimal,
        fractionDigits: Int = 2
    ) -> String {
        let gb = toGB(bytes, standard: standard)
        return "\(formatNumber(gb, fractionDigits: fractionDigits)) \(standard.shortUnitGB)"
    }

    /// Formats a speed in bytes/sec (e.g., `2,4 MB/s`, `180 KB/s`).
    public static func formatSpeed(
        _ bytesPerSec: Double,
        standard: ByteUnitStandard = .decimal
    ) -> String {
        let clamped = max(bytesPerSec, 0)
        let base = standard.base
        let units = standard == .decimal
            ? ["B/s", "KB/s", "MB/s", "GB/s"]
            : ["B/s", "KiB/s", "MiB/s", "GiB/s"]

        if clamped < 1 {
            return "0 KB/s"
        }

        var value = clamped
        var unitIndex = 0
        while value >= base && unitIndex < units.count - 1 {
            value /= base
            unitIndex += 1
        }

        let digits: Int
        if unitIndex <= 1 {
            digits = 0
        } else {
            digits = value >= 100 ? 0 : 1
        }

        return "\(formatNumber(value, fractionDigits: digits)) \(units[unitIndex])"
    }

    /// Compact menu bar speed string (minimal width, readable at a glance).
    public static func formatCompactSpeed(_ bytesPerSec: Double, standard: ByteUnitStandard = .decimal) -> String {
        let clamped = max(bytesPerSec, 0)
        let base = standard.base
        if clamped < base {
            return "0K"
        } else if clamped < base * base {
            let kb = clamped / base
            return String(format: "%.0fK", kb)
        } else if clamped < base * base * base {
            let mb = clamped / (base * base)
            return mb >= 10 ? String(format: "%.0fM", mb) : String(format: "%.1fM", mb)
        } else {
            let gb = clamped / (base * base * base)
            return String(format: "%.1fG", gb)
        }
    }

    public static func formatNumber(_ value: Double, fractionDigits: Int) -> String {
        let clampedDigits = max(fractionDigits, 0)
        let raw = String(format: "%.\(clampedDigits)f", value)
        // Fast Turkish formatting (`.` -> `,` decimal separator, `.` thousands grouping) with zero ICU NumberFormatter allocation
        let isNegative = raw.hasPrefix("-")
        let unsigned = isNegative ? String(raw.dropFirst()) : raw
        let parts = unsigned.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        let intPart = String(parts[0])
        let fracPart = parts.count > 1 ? String(parts[1]) : nil

        let groupedInt: String
        if intPart.count <= 3 {
            groupedInt = intPart
        } else {
            var out = ""
            out.reserveCapacity(intPart.count + intPart.count / 3)
            let chars = Array(intPart)
            for idx in chars.indices {
                let remaining = chars.count - idx
                if idx > 0 && remaining % 3 == 0 {
                    out.append(".")
                }
                out.append(chars[idx])
            }
            groupedInt = out
        }

        let prefix = isNegative ? "-" : ""
        if let fracPart, !fracPart.isEmpty {
            return "\(prefix)\(groupedInt),\(fracPart)"
        }
        return "\(prefix)\(groupedInt)"
    }

    public static func formatPercent(_ ratio: Double) -> String {
        let pct = max(ratio, 0) * 100
        let digits = pct >= 10 ? 1 : 2
        return "%\(formatNumber(pct, fractionDigits: digits))"
    }

    /// Computes Superbox / TurboBox package recommendation based on observed usage in the period.
    public static func recommendPackage(
        usedBytes: UInt64,
        period: BillingPeriod,
        activeDaysWithData: Int,
        standard: ByteUnitStandard = .decimal
    ) -> PackageRecommendation {
        let usedGB = toGB(usedBytes, standard: standard)
        // Use actual tracked days (at least 1) within elapsed period so early partial months project sensibly
        let divisorDays = max(min(activeDaysWithData > 0 ? activeDaysWithData : period.elapsedDays, period.elapsedDays), 1)
        let dailyAvg = usedGB / Double(divisorDays)
        let projectedGB: Double
        if period.isCurrentPeriod {
            projectedGB = max(usedGB, dailyAvg * Double(period.totalDays))
        } else {
            projectedGB = usedGB
        }

        // Recommend with a 15% safety buffer for monthly variance
        let targetWithBuffer = projectedGB * 1.15
        let standardTiers: [(Double, String)] = [
            (100, "100 GB Paket"),
            (150, "150 GB Paket"),
            (200, "200 GB Paket"),
            (250, "250 GB Paket"),
            (500, "500 GB Paket"),
            (750, "750 GB Paket"),
            (1000, "1 TB Paket"),
            (1500, "1,5 TB Paket"),
            (2000, "2 TB Paket")
        ]

        let recommended: (Double?, String)
        if let match = standardTiers.first(where: { $0.0 >= targetWithBuffer }) {
            recommended = (match.0, match.1)
        } else {
            recommended = (nil, "Sınırsız Paket")
        }

        let isPreliminary = period.isCurrentPeriod && divisorDays < 5
        let note: String
        if !period.isCurrentPeriod {
            note = "Tamamlanmış dönem verisine göre %15 güvenlik payıyla hesaplandı."
        } else if divisorDays < 3 {
            note = "Henüz \(divisorDays) günlük veri var. 5+ gün ölçüm sonrası tahmin çok daha keskinleşir."
        } else if divisorDays < 7 {
            note = "\(divisorDays) günlük ortalamaya göre ay sonu tahmini (%15 güvenlik payı dahil)."
        } else {
            note = "\(divisorDays) günlük gerçek kullanım hızınıza göre ay sonu tahmini (%15 güvenlik payı dahil)."
        }

        return PackageRecommendation(
            projectedMonthEndGB: projectedGB,
            dailyAverageGB: dailyAvg,
            recommendedTierLabel: recommended.1,
            recommendedTierGB: recommended.0,
            confidenceNote: note,
            isPreliminary: isPreliminary
        )
    }
}
