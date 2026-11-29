import Foundation
import SightglassHistory
import SightglassInsights
@preconcurrency import UserNotifications

/// Evaluates the stored alert rules against recorded history once a minute and posts a
/// notification for each firing. Rules are those the Alerts area saves (`AlertStore`); with
/// none enabled, it reads nothing. Each rule keeps its own machine, so a firing is posted
/// once and a rule's minimum interval and quiet hours apply.
@MainActor
final class AlertNotifier {
    /// What posts a firing: the system's notification centre in the app, a recorder in tests.
    typealias Post = @MainActor (_ title: String, _ body: String, _ id: String) -> Void
    /// What records a firing on the Timeline: a marker in the recorded history.
    typealias Mark = @MainActor (Marker) async -> Void

    private let history: RecordedHistoryStore
    private let rules: @MainActor () -> [AlertRule]
    private let post: Post
    private let mark: Mark
    private(set) var machines: [String: AlertMachine] = [:]
    private var loop: Task<Void, Never>?
    /// High-severity findings (PRD 6.4): checked every `findingsEvery` minutes, each posted once.
    private let findings: FindingNotifier

    init(history: RecordedHistoryStore, rules: @escaping @MainActor () -> [AlertRule] = { AlertStore.load() },
         post: Post? = nil, mark: Mark? = nil) {
        self.history = history
        self.rules = rules
        self.mark = mark ?? { await history.addMarker($0) }
        let post = post ?? AlertNotifier.systemPost
        self.post = post
        self.findings = FindingNotifier(reader: { history.open(); return history.reader }, post: post)
    }

    static let findingsEvery = 5

    func start() {
        guard loop == nil else { return }
        loop = Task(priority: .utility) { [weak self] in
            var minute = 0
            while !Task.isCancelled {
                await self?.evaluate(at: Date())
                if minute % AlertNotifier.findingsEvery == 0 { await self?.findings.evaluate(at: Date()) }
                minute += 1
                try? await Task.sleep(for: .seconds(AlertRule.step), tolerance: .seconds(10))
            }
        }
    }

    func stop() { loop?.cancel(); loop = nil }

    /// Evaluates every enabled rule at `now` and posts each new firing.
    func evaluate(at now: Date) async {
        let enabled = rules().filter(\.enabled)
        guard !enabled.isEmpty else { return }
        history.open()
        guard let reader = history.reader else { return }
        for rule in enabled {
            var machine = machines[rule.id] ?? AlertMachine()
            let firings = (try? await AlertEvaluator.evaluate(rule, history: reader, at: now, machine: &machine)) ?? []
            machines[rule.id] = machine
            for firing in firings {
                let text = AlertText.notification(rule, firing: firing)
                post(text.title, text.body, "\(rule.id)-\(Int(firing.time.timeIntervalSince1970))")
                // The editor promises "notify, and mark it on the Timeline".
                await mark(Marker(time: firing.time, kind: .alert, value: firing.level, detail: text.title))
            }
        }
    }

    /// Posts through the user notification centre, asking for permission the first time. Only
    /// in a bundled app: the notification centre needs a bundle identifier.
    static let systemPost: Post = { title, body, id in
        guard Bundle.main.bundleIdentifier != nil else { return }
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
        }
    }
}
