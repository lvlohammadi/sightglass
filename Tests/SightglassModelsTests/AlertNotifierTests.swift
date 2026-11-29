import Foundation
import Testing
@testable import SightglassHistory
@testable import SightglassInsights
@testable import SightglassUI

@MainActor
@Suite struct AlertNotifierTests {
    /// Ten minutes of memory above the threshold in a real history file fire the rule once,
    /// and evaluating again posts nothing new.
    @Test func aRuleThatHeldFiresOnce() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("alerts-\(UUID().uuidString).sqlite")
        defer { for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + suffix) } }
        let configuration = HistoryConfiguration(fileURL: url)
        let store = try HistoryStore(configuration: configuration)
        let start = Date(timeIntervalSince1970: (Date().timeIntervalSince1970 / 60).rounded(.down) * 60 - 900)
        for second in stride(from: 0, to: 840, by: 2) {
            await store.record(VitalsSample(time: start.addingTimeInterval(Double(second)), durationNanoseconds: 2_000_000_000,
                                            values: [SeriesValue(.memoryUsed, 16 << 30)]))
        }
        await store.flush()

        let history = RecordedHistoryStore()
        history.open(configuration: configuration)
        let rule = AlertRule(id: "mem", name: "Memory high", subject: .series(.memoryUsed), threshold: Double(12 << 30), duration: 300)
        var posted: [(String, String, String)] = []
        let notifier = AlertNotifier(history: history, rules: { [rule] }, post: { posted.append(($0, $1, $2)) })
        let now = start.addingTimeInterval(900)
        await notifier.evaluate(at: now)
        #expect(posted.count == 1)
        #expect(posted.first?.0 == "Memory high")
        await notifier.evaluate(at: now.addingTimeInterval(60))
        #expect(posted.count == 1)
    }

    @Test func noEnabledRulesReadsNothing() async {
        let history = RecordedHistoryStore()
        var rule = AlertRule(id: "x", name: "x", subject: .series(.memoryUsed), threshold: 1, duration: 60)
        rule.enabled = false
        let notifier = AlertNotifier(history: history, rules: { [rule] }, post: { _, _, _ in Issue.record("posted") })
        await notifier.evaluate(at: Date())
        #expect(history.reader == nil)   // the database was not even opened
    }
}
