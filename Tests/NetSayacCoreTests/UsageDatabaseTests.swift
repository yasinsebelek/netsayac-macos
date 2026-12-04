import Foundation
import Testing
@testable import NetSayacCore

@Suite("UsageDatabase Persistence & Aggregation Tests")
struct UsageDatabaseTests {
    private func makeTempDBURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("NetSayacTests-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("usage.sqlite")
    }

    @Test("Data and checkpoints persist cleanly across database close & reopen (simulating Mac reboot)")
    func persistenceAcrossReopen() throws {
        let url = makeTempDBURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

        // Session 1
        do {
            let db = try UsageDatabase(url: url)
            let cp = InterfaceCheckpoint(
                interfaceName: "en0",
                lastBytesIn: 10_000_000_000,
                lastBytesOut: 2_000_000_000,
                bootTimeSec: 1_700_000_000,
                updatedAt: Date()
            )
            try db.recordTrafficDelta(
                dateKey: "2026-11-28",
                delta: TrafficDelta(bytesIn: 3_000_000_000, bytesOut: 500_000_000, perInterface: ["en0": (3_000_000_000, 500_000_000)]),
                checkpoints: ["en0": cp]
            )
            try db.recordTrafficDelta(
                dateKey: "2026-12-03",
                delta: TrafficDelta(bytesIn: 1_200_000_000, bytesOut: 300_000_000, perInterface: ["en0": (1_200_000_000, 300_000_000)]),
                checkpoints: ["en0": cp]
            )
            try db.recordAppDeltas(
                dateKey: "2026-12-03",
                records: [
                    AppUsageRecord(appKey: "com.apple.Safari", displayName: "Safari", bundlePath: "/Applications/Safari.app", bytesIn: 900_000_000, bytesOut: 100_000_000)
                ]
            )
            var custom = AppSettings.default
            custom.monthlyQuotaGB = 750
            try db.saveSettings(custom)
            db.close()
        }

        // Session 2 (fresh instance opening same SQLite file)
        let db2 = try UsageDatabase(url: url)
        defer { db2.close() }

        let nov = try db2.fetchDailyUsage(for: "2026-11-28")
        #expect(nov.bytesIn == 3_000_000_000)
        #expect(nov.bytesOut == 500_000_000)

        let dec = try db2.fetchDailyUsage(for: "2026-12-03")
        #expect(dec.bytesIn == 1_200_000_000)
        #expect(dec.bytesOut == 300_000_000)

        let months = try db2.fetchMonthlySummaries()
        #expect(months.count == 2)
        #expect(months[0].monthKey == "2026-12")
        #expect(months[1].monthKey == "2026-11")
        #expect(months[1].totalBytes == 3_500_000_000)

        let checkpoints = try db2.loadInterfaceCheckpoints()
        #expect(checkpoints["en0"]?.lastBytesIn == 10_000_000_000)
        #expect(checkpoints["en0"]?.bootTimeSec == 1_700_000_000)

        let apps = try db2.fetchAppUsage(from: "2026-12-01", to: "2026-12-31")
        #expect(apps.count == 1)
        #expect(apps[0].displayName == "Safari")
        #expect(apps[0].bytesIn == 900_000_000)

        let loadedSettings = try db2.loadSettings()
        #expect(loadedSettings.monthlyQuotaGB == 750)
    }

    @Test("Multiple updates on the same day accumulate accurately")
    func sameDayAccumulation() throws {
        let url = makeTempDBURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

        let db = try UsageDatabase(url: url)
        defer { db.close() }

        try db.recordTrafficDelta(dateKey: "2026-12-03", delta: TrafficDelta(bytesIn: 100, bytesOut: 50), checkpoints: [:])
        try db.recordTrafficDelta(dateKey: "2026-12-03", delta: TrafficDelta(bytesIn: 250, bytesOut: 75), checkpoints: [:])

        let rec = try db.fetchDailyUsage(for: "2026-12-03")
        #expect(rec.bytesIn == 350)
        #expect(rec.bytesOut == 125)
    }

    @Test("Legacy AppSettings JSON without newer fields decodes cleanly with safe defaults")
    func legacySettingsMigration() throws {
        let legacyJSON = """
        {
          "monthlyQuotaGB": 250,
          "billingCycleStartDay": 15,
          "unitStandard": "decimal",
          "menuBarDisplayMode": "liveSpeed",
          "autoExportCSVAtMonthEnd": true,
          "quotaAlert80Enabled": true,
          "quotaAlert100Enabled": true,
          "excludedInterfaces": [],
          "includedInterfacesOverride": []
        }
        """
        let decoded = try JSONDecoder().decode(AppSettings.self, from: Data(legacyJSON.utf8))
        #expect(decoded.monthlyQuotaGB == 250)
        #expect(decoded.billingCycleStartDay == 15)
        #expect(decoded.perAppMonitoringEnabled == false)
        #expect(decoded.backgroundPollingIntervalSec == 60)
    }
}
