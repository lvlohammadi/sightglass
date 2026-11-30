import Foundation
import Testing
import SightglassEngine
import SightglassHistory
@testable import SightglassInsights

/// `sightglass insights` and `why` text, word for word, from a synthetic hour of history, in UTC.
/// After an intended change: `SIGHTGLASS_WRITE_GOLDEN=1 swift test --filter GoldenInsightsTests`.
@Suite struct GoldenInsightsTests {
    static let golden = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Golden")

    func check(_ name: String, _ output: String, sourceLocation: SourceLocation = #_sourceLocation) throws {
        let url = Self.golden.appendingPathComponent(name)
        if ProcessInfo.processInfo.environment["SIGHTGLASS_WRITE_GOLDEN"] == "1" { try output.write(to: url, atomically: true, encoding: .utf8) }
        let expected = try String(contentsOf: url, encoding: .utf8)
        #expect(output == expected, "\(name) differs from its golden file", sourceLocation: sourceLocation)
    }

    /// The report without its measured cost, which differs on every run.
    func report(_ request: InsightsRequest) async throws -> InsightsReport {
        var report = try await InsightsEngine(history: await busyHour().build(), timeZone: utc, coreCount: 11).evaluate(request, at: at(60))
        report.cost = .zero
        return report
    }

    @Test func insights() async throws {
        let text = InsightsCLI.text(try await report(.allFindings), lookback: InsightThresholds().lookback, timeZone: utc)
        try check("insights.txt", text)
    }

    @Test func why() async throws {
        try check("why.txt", InsightsCLI.whyText(try await report(InsightsRequest(why: Set(WhyQuestion.allCases))), timeZone: utc))
    }
}
