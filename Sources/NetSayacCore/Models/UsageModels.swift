import Foundation

/// Byte unit standard: ISPs (Superbox, TurboBox, etc.) bill in decimal GB (1 GB = 1,000,000,000 bytes).
/// Binary GiB (1 GiB = 1,073,741,824 bytes) is optionally supported in settings.
public enum ByteUnitStandard: String, CaseIterable, Codable, Sendable, Identifiable {
    case decimal // 1000-based (KB, MB, GB, TB) — ISP / Superbox / TurboBox standard
    case binary  // 1024-based (KiB, MiB, GiB, TiB)

    public var id: String { rawValue }

    public var base: Double {
        switch self {
        case .decimal: return 1_000.0
        case .binary: return 1_024.0
        }
    }

    public var bytesPerGigabyte: Double {
        pow(base, 3)
    }

    public var displayName: String {
        switch self {
        case .decimal: return "Ondalık GB (Operatör / Superbox Standardı — 1 GB = 1000 MB)"
        case .binary: return "İkili GiB (Sistem Standardı — 1 GiB = 1024 MiB)"
        }
    }

    public var shortUnitGB: String {
        switch self {
        case .decimal: return "GB"
        case .binary: return "GiB"
        }
    }
}

public enum MenuBarDisplayMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case liveSpeed
    case monthlyUsage
    case iconOnly

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .liveSpeed: return "Anlık Hız (↓ / ↑)"
        case .monthlyUsage: return "Aylık Kullanım (GB / %)"
        case .iconOnly: return "Sadece İkon"
        }
    }
}

/// Snapshot of a single network interface read from the macOS kernel (`if_data64`).
public struct InterfaceSnapshot: Equatable, Hashable, Sendable, Identifiable {
    public var id: String { name }
    public let name: String
    public let displayName: String
    public let hardwareType: InterfaceHardwareType
    public let bytesIn: UInt64
    public let bytesOut: UInt64
    public let isUp: Bool
    public let isRunning: Bool
    public let isExternalDefault: Bool

    public init(
        name: String,
        displayName: String,
        hardwareType: InterfaceHardwareType,
        bytesIn: UInt64,
        bytesOut: UInt64,
        isUp: Bool,
        isRunning: Bool,
        isExternalDefault: Bool
    ) {
        self.name = name
        self.displayName = displayName
        self.hardwareType = hardwareType
        self.bytesIn = bytesIn
        self.bytesOut = bytesOut
        self.isUp = isUp
        self.isRunning = isRunning
        self.isExternalDefault = isExternalDefault
    }
}

public enum InterfaceHardwareType: String, Codable, Sendable {
    case wifi
    case ethernet
    case cellular
    case vpn
    case loopback
    case peerToPeer
    case bridgeOrVirtual
    case other

    public var localizedLabel: String {
        switch self {
        case .wifi: return "Wi-Fi"
        case .ethernet: return "Ethernet"
        case .cellular: return "Hücresel / USB Modem"
        case .vpn: return "VPN Tüneli (Hariç)"
        case .loopback: return "Yerel Döngü (Hariç)"
        case .peerToPeer: return "AirDrop / AWDL (Hariç)"
        case .bridgeOrVirtual: return "Köprü / Sanal (Hariç)"
        case .other: return "Diğer"
        }
    }
}

/// Persisted checkpoint for an interface to detect reboots and NIC counter resets accurately.
public struct InterfaceCheckpoint: Equatable, Sendable {
    public let interfaceName: String
    public let lastBytesIn: UInt64
    public let lastBytesOut: UInt64
    public let bootTimeSec: Int64
    public let updatedAt: Date

    public init(
        interfaceName: String,
        lastBytesIn: UInt64,
        lastBytesOut: UInt64,
        bootTimeSec: Int64,
        updatedAt: Date
    ) {
        self.interfaceName = interfaceName
        self.lastBytesIn = lastBytesIn
        self.lastBytesOut = lastBytesOut
        self.bootTimeSec = bootTimeSec
        self.updatedAt = updatedAt
    }
}

/// Calculated delta for a single polling interval.
public struct TrafficDelta: Equatable, Sendable {
    public let bytesIn: UInt64
    public let bytesOut: UInt64
    public let perInterface: [String: (bytesIn: UInt64, bytesOut: UInt64)]
    public let didDetectReboot: Bool

    public var totalBytes: UInt64 {
        bytesIn &+ bytesOut
    }

    public init(
        bytesIn: UInt64,
        bytesOut: UInt64,
        perInterface: [String: (bytesIn: UInt64, bytesOut: UInt64)] = [:],
        didDetectReboot: Bool = false
    ) {
        self.bytesIn = bytesIn
        self.bytesOut = bytesOut
        self.perInterface = perInterface
        self.didDetectReboot = didDetectReboot
    }

    public static func == (lhs: TrafficDelta, rhs: TrafficDelta) -> Bool {
        guard lhs.bytesIn == rhs.bytesIn,
              lhs.bytesOut == rhs.bytesOut,
              lhs.didDetectReboot == rhs.didDetectReboot,
              lhs.perInterface.count == rhs.perInterface.count else {
            return false
        }
        for (key, lVal) in lhs.perInterface {
            guard let rVal = rhs.perInterface[key],
                  lVal.bytesIn == rVal.bytesIn,
                  lVal.bytesOut == rVal.bytesOut else {
                return false
            }
        }
        return true
    }
}

/// One day's aggregated usage (`YYYY-MM-DD`).
public struct DailyUsageRecord: Equatable, Hashable, Sendable, Identifiable {
    public var id: String { dateKey }
    public let dateKey: String // "YYYY-MM-DD"
    public let bytesIn: UInt64
    public let bytesOut: UInt64

    public var totalBytes: UInt64 { bytesIn &+ bytesOut }

    public var date: Date? {
        DateKeyFormatter.date(from: dateKey)
    }

    public init(dateKey: String, bytesIn: UInt64, bytesOut: UInt64) {
        self.dateKey = dateKey
        self.bytesIn = bytesIn
        self.bytesOut = bytesOut
    }
}

/// One month's aggregated usage (`YYYY-MM`).
public struct MonthlyUsageRecord: Equatable, Hashable, Sendable, Identifiable {
    public var id: String { monthKey }
    public let monthKey: String // "YYYY-MM"
    public let bytesIn: UInt64
    public let bytesOut: UInt64
    public let activeDays: Int

    public var totalBytes: UInt64 { bytesIn &+ bytesOut }

    public init(monthKey: String, bytesIn: UInt64, bytesOut: UInt64, activeDays: Int = 0) {
        self.monthKey = monthKey
        self.bytesIn = bytesIn
        self.bytesOut = bytesOut
        self.activeDays = activeDays
    }
}

/// Per-application aggregated usage.
public struct AppUsageRecord: Equatable, Hashable, Sendable, Identifiable {
    public var id: String { appKey }
    public let appKey: String       // Bundle ID or normalized process identifier
    public let displayName: String  // Friendly app name (e.g., "Safari", "Google Chrome")
    public let bundlePath: String?  // Path to .app bundle for resolving macOS icon
    public let bytesIn: UInt64
    public let bytesOut: UInt64

    public var totalBytes: UInt64 { bytesIn &+ bytesOut }

    public init(
        appKey: String,
        displayName: String,
        bundlePath: String?,
        bytesIn: UInt64,
        bytesOut: UInt64
    ) {
        self.appKey = appKey
        self.displayName = displayName
        self.bundlePath = bundlePath
        self.bytesIn = bytesIn
        self.bytesOut = bytesOut
    }
}

/// Single real-time speed sample for live chart.
public struct LiveSpeedSample: Equatable, Sendable, Identifiable {
    public let id: UUID
    public let timestamp: Date
    public let downloadBytesPerSec: Double
    public let uploadBytesPerSec: Double

    public init(
        id: UUID = UUID(),
        timestamp: Date,
        downloadBytesPerSec: Double,
        uploadBytesPerSec: Double
    ) {
        self.id = id
        self.timestamp = timestamp
        self.downloadBytesPerSec = downloadBytesPerSec
        self.uploadBytesPerSec = uploadBytesPerSec
    }
}

/// User-configurable preferences persisted locally.
public struct AppSettings: Equatable, Codable, Sendable {
    public var monthlyQuotaGB: Double
    public var billingCycleStartDay: Int // 1...28 (1 = calendar month)
    public var unitStandard: ByteUnitStandard
    public var menuBarDisplayMode: MenuBarDisplayMode
    public var autoExportCSVAtMonthEnd: Bool
    public var quotaAlert80Enabled: Bool
    public var quotaAlert100Enabled: Bool
    public var excludedInterfaces: Set<String>
    public var includedInterfacesOverride: Set<String>
    /// Optional per-application tracking (`nettop`). Default `false` for zero background subprocess overhead.
    public var perAppMonitoringEnabled: Bool
    /// Background polling interval in seconds while Wi-Fi is active and UI windows are closed (default 60s).
    /// 64-bit kernel counters accumulate continuously, so 60s preserves 100% byte accuracy with ~0.0% CPU.
    public var backgroundPollingIntervalSec: Int

    public static let `default` = AppSettings(
        monthlyQuotaGB: 500,
        billingCycleStartDay: 1,
        unitStandard: .decimal,
        menuBarDisplayMode: .monthlyUsage,
        autoExportCSVAtMonthEnd: true,
        quotaAlert80Enabled: true,
        quotaAlert100Enabled: true,
        excludedInterfaces: [],
        includedInterfacesOverride: [],
        perAppMonitoringEnabled: false,
        backgroundPollingIntervalSec: 60
    )

    public init(
        monthlyQuotaGB: Double,
        billingCycleStartDay: Int,
        unitStandard: ByteUnitStandard,
        menuBarDisplayMode: MenuBarDisplayMode,
        autoExportCSVAtMonthEnd: Bool,
        quotaAlert80Enabled: Bool,
        quotaAlert100Enabled: Bool,
        excludedInterfaces: Set<String>,
        includedInterfacesOverride: Set<String>,
        perAppMonitoringEnabled: Bool = false,
        backgroundPollingIntervalSec: Int = 60
    ) {
        self.monthlyQuotaGB = monthlyQuotaGB
        self.billingCycleStartDay = min(max(billingCycleStartDay, 1), 28)
        self.unitStandard = unitStandard
        self.menuBarDisplayMode = menuBarDisplayMode
        self.autoExportCSVAtMonthEnd = autoExportCSVAtMonthEnd
        self.quotaAlert80Enabled = quotaAlert80Enabled
        self.quotaAlert100Enabled = quotaAlert100Enabled
        self.excludedInterfaces = excludedInterfaces
        self.includedInterfacesOverride = includedInterfacesOverride
        self.perAppMonitoringEnabled = perAppMonitoringEnabled
        self.backgroundPollingIntervalSec = min(max(backgroundPollingIntervalSec, 5), 600)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let def = AppSettings.default
        self.monthlyQuotaGB = try c.decodeIfPresent(Double.self, forKey: .monthlyQuotaGB) ?? def.monthlyQuotaGB
        let rawDay = try c.decodeIfPresent(Int.self, forKey: .billingCycleStartDay) ?? def.billingCycleStartDay
        self.billingCycleStartDay = min(max(rawDay, 1), 28)
        self.unitStandard = try c.decodeIfPresent(ByteUnitStandard.self, forKey: .unitStandard) ?? def.unitStandard
        self.menuBarDisplayMode = try c.decodeIfPresent(MenuBarDisplayMode.self, forKey: .menuBarDisplayMode) ?? def.menuBarDisplayMode
        self.autoExportCSVAtMonthEnd = try c.decodeIfPresent(Bool.self, forKey: .autoExportCSVAtMonthEnd) ?? def.autoExportCSVAtMonthEnd
        self.quotaAlert80Enabled = try c.decodeIfPresent(Bool.self, forKey: .quotaAlert80Enabled) ?? def.quotaAlert80Enabled
        self.quotaAlert100Enabled = try c.decodeIfPresent(Bool.self, forKey: .quotaAlert100Enabled) ?? def.quotaAlert100Enabled
        self.excludedInterfaces = try c.decodeIfPresent(Set<String>.self, forKey: .excludedInterfaces) ?? def.excludedInterfaces
        self.includedInterfacesOverride = try c.decodeIfPresent(Set<String>.self, forKey: .includedInterfacesOverride) ?? def.includedInterfacesOverride
        self.perAppMonitoringEnabled = try c.decodeIfPresent(Bool.self, forKey: .perAppMonitoringEnabled) ?? def.perAppMonitoringEnabled
        let rawInterval = try c.decodeIfPresent(Int.self, forKey: .backgroundPollingIntervalSec) ?? def.backgroundPollingIntervalSec
        self.backgroundPollingIntervalSec = min(max(rawInterval, 5), 600)
    }

    public var monthlyQuotaBytes: UInt64 {
        UInt64(max(monthlyQuotaGB, 1) * unitStandard.bytesPerGigabyte)
    }
}

/// Represents a billing period date range (inclusive).
public struct BillingPeriod: Equatable, Hashable, Sendable {
    public let label: String          // e.g. "Aralık 2026" or "15 Kas – 14 Ara 2026"
    public let periodKey: String      // e.g. "2026-12"
    public let startDateKey: String   // "YYYY-MM-DD"
    public let endDateKey: String     // "YYYY-MM-DD"
    public let totalDays: Int
    public let elapsedDays: Int       // Days elapsed so far (1...totalDays)
    public let isCurrentPeriod: Bool

    public var remainingDays: Int {
        max(totalDays - elapsedDays, 0)
    }

    public init(
        label: String,
        periodKey: String,
        startDateKey: String,
        endDateKey: String,
        totalDays: Int,
        elapsedDays: Int,
        isCurrentPeriod: Bool
    ) {
        self.label = label
        self.periodKey = periodKey
        self.startDateKey = startDateKey
        self.endDateKey = endDateKey
        self.totalDays = totalDays
        self.elapsedDays = elapsedDays
        self.isCurrentPeriod = isCurrentPeriod
    }
}

/// Superbox / TurboBox package sizing recommendation.
public struct PackageRecommendation: Equatable, Sendable {
    public let projectedMonthEndGB: Double
    public let dailyAverageGB: Double
    public let recommendedTierLabel: String
    public let recommendedTierGB: Double?
    public let confidenceNote: String
    public let isPreliminary: Bool

    public init(
        projectedMonthEndGB: Double,
        dailyAverageGB: Double,
        recommendedTierLabel: String,
        recommendedTierGB: Double?,
        confidenceNote: String,
        isPreliminary: Bool
    ) {
        self.projectedMonthEndGB = projectedMonthEndGB
        self.dailyAverageGB = dailyAverageGB
        self.recommendedTierLabel = recommendedTierLabel
        self.recommendedTierGB = recommendedTierGB
        self.confidenceNote = confidenceNote
        self.isPreliminary = isPreliminary
    }
}

/// Thread-safe helper for `YYYY-MM-DD` and `YYYY-MM` formatting using local timezone.
public enum DateKeyFormatter {
    public static func dayKey(for date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 1970, c.month ?? 1, c.day ?? 1)
    }

    public static func monthKey(for date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month], from: date)
        return String(format: "%04d-%02d", c.year ?? 1970, c.month ?? 1)
    }

    public static func date(from dayKey: String, calendar: Calendar = .current) -> Date? {
        let parts = dayKey.split(separator: "-")
        guard parts.count == 3,
              let y = Int(parts[0]),
              let m = Int(parts[1]),
              let d = Int(parts[2]) else { return nil }
        var comps = DateComponents()
        comps.year = y
        comps.month = m
        comps.day = d
        return calendar.date(from: comps)
    }

    private static let turkishMonthsFull = [
        "Ocak", "Şubat", "Mart", "Nisan", "Mayıs", "Haziran",
        "Temmuz", "Ağustos", "Eylül", "Ekim", "Kasım", "Aralık"
    ]
    private static let turkishMonthsShort = [
        "Oca", "Şub", "Mar", "Nis", "May", "Haz",
        "Tem", "Ağu", "Eyl", "Eki", "Kas", "Ara"
    ]

    public static func monthDisplayName(for monthKey: String, locale: Locale = Locale(identifier: "tr_TR")) -> String {
        let parts = monthKey.split(separator: "-")
        if parts.count == 2,
           let y = Int(parts[0]),
           let m = Int(parts[1]),
           (1...12).contains(m) {
            return "\(turkishMonthsFull[m - 1]) \(y)"
        }
        return monthKey
    }

    public static func shortDayLabel(for dayKey: String, locale: Locale = Locale(identifier: "tr_TR")) -> String {
        let parts = dayKey.split(separator: "-")
        if parts.count == 3,
           let m = Int(parts[1]),
           let d = Int(parts[2]),
           (1...12).contains(m) {
            return "\(d) \(turkishMonthsShort[m - 1])"
        }
        return dayKey
    }

    /// Computes a `BillingPeriod` containing `referenceDate` (or offset by `monthOffset` months, where 0 is current, -1 is previous).
    public static func billingPeriod(
        for referenceDate: Date = Date(),
        cycleStartDay: Int = 1,
        monthOffset: Int = 0,
        calendar: Calendar = .current,
        locale: Locale = Locale(identifier: "tr_TR")
    ) -> BillingPeriod {
        let safeStartDay = min(max(cycleStartDay, 1), 28)
        let todayStart = calendar.startOfDay(for: referenceDate)

        if safeStartDay == 1 {
            // Standard calendar month
            let comps = calendar.dateComponents([.year, .month], from: todayStart)
            guard let baseMonthStart = calendar.date(from: comps),
                  let targetStart = calendar.date(byAdding: .month, value: monthOffset, to: baseMonthStart),
                  let nextMonthStart = calendar.date(byAdding: .month, value: 1, to: targetStart),
                  let targetEnd = calendar.date(byAdding: .day, value: -1, to: nextMonthStart) else {
                let key = monthKey(for: todayStart, calendar: calendar)
                let day = dayKey(for: todayStart, calendar: calendar)
                return BillingPeriod(label: key, periodKey: key, startDateKey: day, endDateKey: day, totalDays: 30, elapsedDays: 1, isCurrentPeriod: monthOffset == 0)
            }

            let totalDays = (calendar.dateComponents([.day], from: targetStart, to: targetEnd).day ?? 29) + 1
            let isCurrent = monthOffset == 0
            let elapsedDays: Int
            if isCurrent {
                elapsedDays = min(max((calendar.dateComponents([.day], from: targetStart, to: todayStart).day ?? 0) + 1, 1), totalDays)
            } else {
                elapsedDays = totalDays
            }

            let mKey = monthKey(for: targetStart, calendar: calendar)
            let label = monthDisplayName(for: mKey, locale: locale)
            return BillingPeriod(
                label: label,
                periodKey: mKey,
                startDateKey: dayKey(for: targetStart, calendar: calendar),
                endDateKey: dayKey(for: targetEnd, calendar: calendar),
                totalDays: totalDays,
                elapsedDays: elapsedDays,
                isCurrentPeriod: isCurrent
            )
        } else {
            // Custom billing cycle (e.g., 15th to 14th)
            let todayComps = calendar.dateComponents([.year, .month, .day], from: todayStart)
            let currentDay = todayComps.day ?? 1
            let anchorComps = DateComponents(year: todayComps.year, month: todayComps.month, day: safeStartDay)
            var currentCycleStart = calendar.date(from: anchorComps) ?? todayStart
            if currentDay < safeStartDay {
                currentCycleStart = calendar.date(byAdding: .month, value: -1, to: currentCycleStart) ?? currentCycleStart
            }
            let targetStart = calendar.date(byAdding: .month, value: monthOffset, to: currentCycleStart) ?? currentCycleStart
            let nextCycleStart = calendar.date(byAdding: .month, value: 1, to: targetStart) ?? targetStart
            let targetEnd = calendar.date(byAdding: .day, value: -1, to: nextCycleStart) ?? targetStart

            let totalDays = (calendar.dateComponents([.day], from: targetStart, to: targetEnd).day ?? 29) + 1
            let isCurrent = monthOffset == 0
            let elapsedDays = isCurrent
                ? min(max((calendar.dateComponents([.day], from: targetStart, to: todayStart).day ?? 0) + 1, 1), totalDays)
                : totalDays

            let df = DateFormatter()
            df.locale = locale
            df.dateFormat = "d MMM"
            let yearDF = DateFormatter()
            yearDF.locale = locale
            yearDF.dateFormat = "yyyy"

            let label = "\(df.string(from: targetStart)) – \(df.string(from: targetEnd)) \(yearDF.string(from: targetEnd))"
            let pKey = "\(dayKey(for: targetStart, calendar: calendar))_\(dayKey(for: targetEnd, calendar: calendar))"

            return BillingPeriod(
                label: label,
                periodKey: pKey,
                startDateKey: dayKey(for: targetStart, calendar: calendar),
                endDateKey: dayKey(for: targetEnd, calendar: calendar),
                totalDays: totalDays,
                elapsedDays: elapsedDays,
                isCurrentPeriod: isCurrent
            )
        }
    }

    /// Returns all `YYYY-MM-DD` keys in a period (inclusive).
    public static func allDayKeys(in period: BillingPeriod, calendar: Calendar = .current) -> [String] {
        guard let start = date(from: period.startDateKey, calendar: calendar),
              let end = date(from: period.endDateKey, calendar: calendar) else {
            return []
        }
        var keys: [String] = []
        var cursor = start
        while cursor <= end {
            keys.append(dayKey(for: cursor, calendar: calendar))
            guard let next = calendar.date(byAdding: .day, value: 1, to: cursor) else { break }
            cursor = next
        }
        return keys
    }
}
