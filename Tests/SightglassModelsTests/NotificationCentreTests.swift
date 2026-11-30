import Foundation
import Synchronization
import Testing
@testable import SightglassHistory
@testable import SightglassInsights
@testable import SightglassUI

/// Stands in for the user notification centre: answers the permission question as told and
/// records what is added.
final class MockCentre: NotificationCentre {
    let grants: Bool
    let asked = Mutex(0)
    let added = Mutex<[(id: String, title: String, body: String)]>([])
    init(grants: Bool) { self.grants = grants }
    func requestAuthorization(_ done: @escaping @Sendable (Bool) -> Void) {
        asked.withLock { $0 += 1 }
        done(grants)
    }
    func add(id: String, title: String, body: String) { added.withLock { $0.append((id, title, body)) } }
}

@MainActor
@Suite struct NotificationCentreTests {
    @Test func grantedPostsOneNotificationWithItsId() {
        let centre = MockCentre(grants: true)
        AlertNotifier.post(through: centre, title: "Memory high", body: "Above 12 GB for 5 min", id: "mem-1")
        #expect(centre.asked.withLock { $0 } == 1)
        let added = centre.added.withLock { $0 }
        #expect(added.count == 1)
        #expect(added.first?.id == "mem-1" && added.first?.title == "Memory high")
    }

    @Test func refusedPostsNothing() {
        let centre = MockCentre(grants: false)
        AlertNotifier.post(through: centre, title: "Memory high", body: "x", id: "mem-1")
        #expect(centre.asked.withLock { $0 } == 1)
        #expect(centre.added.withLock { $0 }.isEmpty)
    }

    /// A rule that held in a real history file, posted through the centre: the whole path
    /// from firing to the request the system would show.
    @Test func aFiringRuleReachesTheCentre() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("alerts-centre-\(UUID().uuidString).sqlite")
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
        let centre = MockCentre(grants: true)
        let notifier = AlertNotifier(history: history, rules: { [rule] },
                                     post: { AlertNotifier.post(through: centre, title: $0, body: $1, id: $2) }, mark: { _ in })
        await notifier.evaluate(at: start.addingTimeInterval(900))
        let added = centre.added.withLock { $0 }
        #expect(added.count == 1)
        #expect(added.first?.title == "Memory high")
        #expect(added.first?.id.hasPrefix("mem-") == true)
    }
}
