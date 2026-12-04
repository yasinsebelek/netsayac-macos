import Foundation
import Testing
@testable import NetSayacCore

@Suite("ByteFormatting & BillingPeriod Tests")
struct ByteFormattingTests {
    @Test("Decimal GB vs Binary GiB conversion matches ISP vs OS standards")
    func decimalVsBinaryGB() {
        let oneBillionBytes: UInt64 = 1_000_000_000
        #expect(abs(ByteFormatting.toGB(oneBillionBytes, standard: .decimal) - 1.0) < 0.0001)

        let oneGiB: UInt64 = 1_073_741_824
        #expect(abs(ByteFormatting.toGB(oneGiB, standard: .binary) - 1.0) < 0.0001)
    }

    @Test("Superbox/TurboBox package recommendation applies 15% safety buffer accurately")
    func packageRecommendations() {
        let period = BillingPeriod(
            label: "Aralık 2026",
            periodKey: "2026-12",
            startDateKey: "2026-12-01",
            endDateKey: "2026-12-31",
            totalDays: 31,
            elapsedDays: 10,
            isCurrentPeriod: true
        )

        // 100 GB in 10 days -> 10 GB/day -> 310 GB projected -> with 15% buffer = 356.5 GB -> 500 GB Paket
        let rec500 = ByteFormatting.recommendPackage(
            usedBytes: 100_000_000_000,
            period: period,
            activeDaysWithData: 10,
            standard: .decimal
        )
        #expect(abs(rec500.dailyAverageGB - 10.0) < 0.01)
        #expect(abs(rec500.projectedMonthEndGB - 310.0) < 0.1)
        #expect(rec500.recommendedTierGB == 500)
        #expect(rec500.recommendedTierLabel == "500 GB Paket")
        #expect(rec500.isPreliminary == false)

        // 300 GB in 10 days -> 930 GB projected -> with 15% buffer = 1069.5 GB -> 1,5 TB Paket
        let rec1500 = ByteFormatting.recommendPackage(
            usedBytes: 300_000_000_000,
            period: period,
            activeDaysWithData: 10,
            standard: .decimal
        )
        #expect(rec1500.recommendedTierGB == 1500)
    }

    @Test("BillingPeriod handles calendar months and custom billing cycle days")
    func billingPeriodCalculation() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/Istanbul")!
        let dec3 = cal.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 12))!

        // Calendar month (cycleStartDay = 1)
        let calPeriod = DateKeyFormatter.billingPeriod(for: dec3, cycleStartDay: 1, monthOffset: 0, calendar: cal)
        #expect(calPeriod.startDateKey == "2026-12-01")
        #expect(calPeriod.endDateKey == "2026-12-31")
        #expect(calPeriod.totalDays == 31)
        #expect(calPeriod.elapsedDays == 3)

        // Custom billing day 15 on Dec 3 -> cycle is Nov 15 to Dec 14
        let customPeriod = DateKeyFormatter.billingPeriod(for: dec3, cycleStartDay: 15, monthOffset: 0, calendar: cal)
        #expect(customPeriod.startDateKey == "2026-11-15")
        #expect(customPeriod.endDateKey == "2026-12-14")
        #expect(customPeriod.totalDays == 30)
        #expect(customPeriod.elapsedDays == 19)
    }
}
