import Foundation
import Testing
@testable import NetSayacCore

@Suite("CSVExporter & LaunchAgent Tests")
struct CSVExporterTests {
    @Test("CSV export includes UTF-8 BOM, summary metrics, daily breakdown, and per-app table")
    func generatesCompleteCSVReport() {
        let period = BillingPeriod(
            label: "Kasım 2026",
            periodKey: "2026-11",
            startDateKey: "2026-11-01",
            endDateKey: "2026-11-03",
            totalDays: 3,
            elapsedDays: 3,
            isCurrentPeriod: false
        )
        let daily = [
            DailyUsageRecord(dateKey: "2026-11-01", bytesIn: 2_000_000_000, bytesOut: 500_000_000),
            DailyUsageRecord(dateKey: "2026-11-03", bytesIn: 1_000_000_000, bytesOut: 250_000_000)
        ]
        let apps = [
            AppUsageRecord(appKey: "com.google.Chrome", displayName: "Google Chrome", bundlePath: nil, bytesIn: 2_500_000_000, bytesOut: 400_000_000)
        ]

        var settings = AppSettings.default
        settings.monthlyQuotaGB = 250

        let csv = CSVExporter.generateMonthlyReportCSV(
            period: period,
            dailyRecords: daily,
            appRecords: apps,
            settings: settings
        )

        #expect(csv.hasPrefix("\u{FEFF}"))
        #expect(csv.contains("Toplam Indirme (GB),3.000"))
        #expect(csv.contains("Toplam Yukleme (GB),0.750"))
        #expect(csv.contains("Genel Toplam (GB),3.750"))
        #expect(csv.contains("Aylik Kota (GB),250.00"))
        #expect(csv.contains("2026-11-01,2.0000,0.5000,2.5000,2000000000,500000000,2500000000"))
        // Zero-filled inactive day 2026-11-02 should be included
        #expect(csv.contains("2026-11-02,0.0000,0.0000,0.0000,0,0,0"))
        #expect(csv.contains("Google Chrome,2.5000,0.4000,2.9000"))
    }

    @Test("LaunchAgentManager creates and removes plist cleanly")
    func launchAgentEnableDisable() throws {
        let tempPlist = FileManager.default.temporaryDirectory
            .appendingPathComponent("NetSayacLaunchAgent-\(UUID().uuidString)")
            .appendingPathComponent("com.netsayac.app.plist")
        defer { try? FileManager.default.removeItem(at: tempPlist.deletingLastPathComponent()) }

        #expect(LaunchAgentManager.isEnabled(plistURL: tempPlist) == false)

        try LaunchAgentManager.enable(executablePath: "/Applications/NetSayac.app/Contents/MacOS/NetSayac", plistURL: tempPlist)
        #expect(LaunchAgentManager.isEnabled(plistURL: tempPlist) == true)

        let data = try Data(contentsOf: tempPlist)
        let parsed = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        #expect(parsed?["Label"] as? String == "com.netsayac.app")
        #expect(parsed?["RunAtLoad"] as? Bool == true)
        #expect(parsed?["ProgramArguments"] as? [String] == ["/Applications/NetSayac.app/Contents/MacOS/NetSayac", "--background"])

        try LaunchAgentManager.disable(plistURL: tempPlist)
        #expect(LaunchAgentManager.isEnabled(plistURL: tempPlist) == false)
    }
}
