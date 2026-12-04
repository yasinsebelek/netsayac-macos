import Testing
@testable import NetSayacCore

@Suite("NettopParser & DeltaTracker Tests")
struct NettopParserTests {
    @Test("Parses real macOS nettop CSV lines including spaces and dots in process names")
    func parsesRealMacOSLines() {
        #expect(NettopParser.isHeaderLine(",bytes_in,bytes_out,") == true)
        #expect(NettopParser.parseLine(",bytes_in,bytes_out,") == nil)

        let row1 = NettopParser.parseLine("ChatGPT Classic.1241,150736,2721376,")
        #expect(row1 == NettopSampleRow(processName: "ChatGPT Classic", pid: 1241, bytesIn: 150_736, bytesOut: 2_721_376))

        let row2 = NettopParser.parseLine("com.apple.WebKit.Networking.5521,987654321,1234567,")
        #expect(row2 == NettopSampleRow(processName: "com.apple.WebKit.Networking", pid: 5521, bytesIn: 987_654_321, bytesOut: 1_234_567))

        let row3 = NettopParser.parseLine("apsd.394,6168,12533,")
        #expect(row3 == NettopSampleRow(processName: "apsd", pid: 394, bytesIn: 6168, bytesOut: 12533))
    }

    @Test("DeltaTracker skips first batch baseline and computes exact deltas for subsequent ticks")
    func deltaTrackerBaselineAndDeltas() {
        let tracker = NettopDeltaTracker()

        // Batch 1 (baseline): should emit zero deltas
        let b1 = tracker.ingestBatch([
            NettopSampleRow(processName: "Safari", pid: 100, bytesIn: 5_000_000, bytesOut: 500_000),
            NettopSampleRow(processName: "Mail", pid: 200, bytesIn: 100_000, bytesOut: 20_000)
        ])
        #expect(b1.isEmpty)

        // Batch 2: Safari grows, Mail unchanged, new process curl appears
        let b2 = tracker.ingestBatch([
            NettopSampleRow(processName: "Safari", pid: 100, bytesIn: 7_500_000, bytesOut: 600_000),
            NettopSampleRow(processName: "Mail", pid: 200, bytesIn: 100_000, bytesOut: 20_000),
            NettopSampleRow(processName: "curl", pid: 999, bytesIn: 250_000, bytesOut: 10_000)
        ])

        let byName = Dictionary(uniqueKeysWithValues: b2.map { ($0.processName, $0) })
        #expect(byName.count == 2)
        #expect(byName["Safari"]?.bytesIn == 2_500_000)
        #expect(byName["Safari"]?.bytesOut == 100_000)
        #expect(byName["curl"]?.bytesIn == 250_000)
        #expect(byName["curl"]?.bytesOut == 10_000)
    }

    @Test("Friendly name normalization groups browser helpers and labels macOS daemons")
    func friendlyNames() {
        #expect(NettopParser.friendlyName(for: "Google Chrome Helper (Renderer)").displayName == "Google Chrome")
        #expect(NettopParser.friendlyName(for: "com.apple.WebKit.Networking").displayName == "Safari / WebKit")
        #expect(NettopParser.friendlyName(for: "cloudd").displayName == "iCloud (cloudd)")
    }
}
