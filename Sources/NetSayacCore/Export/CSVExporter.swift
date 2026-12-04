import Foundation

/// Generates UTF-8 (with BOM for Excel/Numbers compatibility) monthly internet usage CSV reports.
public enum CSVExporter {
    public static func defaultAutoExportDirectory() -> URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Documents")
        return docs.appendingPathComponent("NetSayac Raporlari", isDirectory: true)
    }

    public static func suggestedFilename(for period: BillingPeriod) -> String {
        "NetSayac_Rapor_\(period.periodKey).csv"
    }

    /// Builds a complete CSV document (UTF-8 BOM + Summary + Daily Breakdown + Per-App Usage).
    public static func generateMonthlyReportCSV(
        period: BillingPeriod,
        dailyRecords: [DailyUsageRecord],
        appRecords: [AppUsageRecord],
        settings: AppSettings,
        generatedAt: Date = Date()
    ) -> String {
        let unit = settings.unitStandard
        let unitLabel = unit.shortUnitGB
        let byDate = Dictionary(uniqueKeysWithValues: dailyRecords.map { ($0.dateKey, $0) })
        let allDays = DateKeyFormatter.allDayKeys(in: period)

        let totalIn = dailyRecords.reduce(UInt64(0)) { $0 &+ $1.bytesIn }
        let totalOut = dailyRecords.reduce(UInt64(0)) { $0 &+ $1.bytesOut }
        let totalAll = totalIn &+ totalOut
        let activeDays = dailyRecords.filter { $0.totalBytes > 0 }.count

        let totalInGB = ByteFormatting.toGB(totalIn, standard: unit)
        let totalOutGB = ByteFormatting.toGB(totalOut, standard: unit)
        let totalGB = ByteFormatting.toGB(totalAll, standard: unit)
        let quotaGB = settings.monthlyQuotaGB
        let remainingGB = quotaGB - totalGB
        let usageRatio = quotaGB > 0 ? (totalGB / quotaGB) * 100.0 : 0.0

        let recommendation = ByteFormatting.recommendPackage(
            usedBytes: totalAll,
            period: period,
            activeDaysWithData: activeDays,
            standard: unit
        )

        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.formatOptions = [.withFullDate, .withTime, .withColonSeparatorInTime]

        var lines: [String] = []
        // Section 1: Monthly Summary
        lines.append("NetSayac Aylik Internet Kullanim Raporu")
        lines.append("Donem,\(escapeCSV(period.label))")
        lines.append("Baslangic Tarihi,\(period.startDateKey)")
        lines.append("Bitis Tarihi,\(period.endDateKey)")
        lines.append("Olusturma Zamani,\(isoFormatter.string(from: generatedAt))")
        lines.append("Birim Standardi,\(unit == .decimal ? "Ondalik GB (1 GB = 1000^3 Byte - Operator Standardi)" : "Ikili GiB (1 GiB = 1024^3 Byte)")")
        lines.append("")
        lines.append("Ozet Metrik,Deger")
        lines.append("Toplam Indirme (\(unitLabel)),\(csvDecimal(totalInGB, digits: 3))")
        lines.append("Toplam Yukleme (\(unitLabel)),\(csvDecimal(totalOutGB, digits: 3))")
        lines.append("Genel Toplam (\(unitLabel)),\(csvDecimal(totalGB, digits: 3))")
        lines.append("Aylik Kota (\(unitLabel)),\(csvDecimal(quotaGB, digits: 2))")
        lines.append("Kalan Kota (\(unitLabel)),\(csvDecimal(remainingGB, digits: 3))")
        lines.append("Kota Kullanim Orani (%),\(csvDecimal(usageRatio, digits: 2))")
        lines.append("Gunluk Ortalama (\(unitLabel)),\(csvDecimal(recommendation.dailyAverageGB, digits: 3))")
        lines.append("Onerilen Superbox/TurboBox Paketi,\(escapeCSV(recommendation.recommendedTierLabel))")
        lines.append("")

        // Section 2: Daily Breakdown
        lines.append("Gunluk Kullanim Dagilimi")
        lines.append("Tarih,Indirme (\(unitLabel)),Yukleme (\(unitLabel)),Toplam (\(unitLabel)),Indirme (Byte),Yukleme (Byte),Toplam (Byte)")

        for dayKey in allDays {
            let rec = byDate[dayKey] ?? DailyUsageRecord(dateKey: dayKey, bytesIn: 0, bytesOut: 0)
            let dInGB = ByteFormatting.toGB(rec.bytesIn, standard: unit)
            let dOutGB = ByteFormatting.toGB(rec.bytesOut, standard: unit)
            let dTotGB = ByteFormatting.toGB(rec.totalBytes, standard: unit)
            lines.append([
                dayKey,
                csvDecimal(dInGB, digits: 4),
                csvDecimal(dOutGB, digits: 4),
                csvDecimal(dTotGB, digits: 4),
                String(rec.bytesIn),
                String(rec.bytesOut),
                String(rec.totalBytes)
            ].joined(separator: ","))
        }

        // Section 3: Per-Application Breakdown
        if !appRecords.isEmpty {
            let appTotalBytes = appRecords.reduce(UInt64(0)) { $0 &+ $1.totalBytes }
            lines.append("")
            lines.append("Uygulama Bazli Kullanim (nettop olcumu)")
            lines.append("Uygulama,Indirme (\(unitLabel)),Yukleme (\(unitLabel)),Toplam (\(unitLabel)),Pay (%),Indirme (Byte),Yukleme (Byte)")

            for app in appRecords {
                let aInGB = ByteFormatting.toGB(app.bytesIn, standard: unit)
                let aOutGB = ByteFormatting.toGB(app.bytesOut, standard: unit)
                let aTotGB = ByteFormatting.toGB(app.totalBytes, standard: unit)
                let share = appTotalBytes > 0 ? (Double(app.totalBytes) / Double(appTotalBytes)) * 100.0 : 0.0
                lines.append([
                    escapeCSV(app.displayName),
                    csvDecimal(aInGB, digits: 4),
                    csvDecimal(aOutGB, digits: 4),
                    csvDecimal(aTotGB, digits: 4),
                    csvDecimal(share, digits: 2),
                    String(app.bytesIn),
                    String(app.bytesOut)
                ].joined(separator: ","))
            }
        }

        // UTF-8 BOM prefix ensures Excel & Numbers open Turkish UTF-8 seamlessly
        return "\u{FEFF}" + lines.joined(separator: "\r\n") + "\r\n"
    }

    /// Writes the CSV report to disk at `destinationURL`.
    public static func writeReport(
        csvContent: String,
        to destinationURL: URL
    ) throws {
        let dir = destinationURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try csvContent.write(to: destinationURL, atomically: true, encoding: .utf8)
    }

    /// Automatically exports the completed previous billing period if it has data and has not yet been exported.
    @discardableResult
    public static func exportCompletedPreviousPeriodIfNeeded(
        database: UsageDatabase,
        settings: AppSettings,
        now: Date = Date(),
        directory: URL = defaultAutoExportDirectory()
    ) throws -> URL? {
        guard settings.autoExportCSVAtMonthEnd else { return nil }

        let prevPeriod = DateKeyFormatter.billingPeriod(
            for: now,
            cycleStartDay: settings.billingCycleStartDay,
            monthOffset: -1
        )

        let metaKey = "auto_exported_\(prevPeriod.periodKey)"
        if (try? database.getMetadata(key: metaKey)) == "1" {
            return nil
        }

        let daily = try database.fetchDailyUsage(from: prevPeriod.startDateKey, to: prevPeriod.endDateKey)
        let total = daily.reduce(UInt64(0)) { $0 &+ $1.totalBytes }
        guard total > 0 else { return nil }

        let apps = try database.fetchAppUsage(from: prevPeriod.startDateKey, to: prevPeriod.endDateKey)
        let csv = generateMonthlyReportCSV(
            period: prevPeriod,
            dailyRecords: daily,
            appRecords: apps,
            settings: settings,
            generatedAt: now
        )
        let dest = directory.appendingPathComponent(suggestedFilename(for: prevPeriod))
        try writeReport(csvContent: csv, to: dest)
        try database.setMetadata(key: metaKey, value: "1")
        return dest
    }

    private static func csvDecimal(_ value: Double, digits: Int) -> String {
        String(format: "%.\(digits)f", value)
    }

    private static func escapeCSV(_ value: String) -> String {
        if value.contains(",") || value.contains("\"") || value.contains("\n") || value.contains("\r") {
            return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return value
    }
}
