import Foundation
import SightglassHistory
import SightglassInsights

/// Posts a notification for each critical finding (PRD 6.4, DESIGN 2 "Notification"), once per
/// finding: the ledger keeps a finding's identity while its episode continues, and posted
/// identities are remembered. Off when the person turns "Notify for critical findings" off in
/// Insights, and for rules switched off there. macOS's own permission still applies.
@MainActor
final class FindingNotifier {
    private let reader: @MainActor () -> (any HistoryQuerying)?
    private let post: AlertNotifier.Post
    private let persist: Bool
    private var ledger: FindingLedger
    private(set) var posted: Set<String>

    init(reader: @escaping @MainActor () -> (any HistoryQuerying)?, post: @escaping AlertNotifier.Post, persist: Bool = true) {
        self.reader = reader
        self.post = post
        self.persist = persist
        ledger = persist ? InsightsPreferences.notifierLedger : FindingLedger()
        posted = persist ? InsightsPreferences.posted : []
    }

    /// Evaluates the rules at `now` and posts each open critical finding not posted before.
    func evaluate(at now: Date, enabled: Bool = InsightsPreferences.notifyFindings,
                  disabled: Set<FindingRule> = InsightsPreferences.disabledRules) async {
        guard enabled, let history = reader() else { return }
        let rules = Set(FindingRule.allCases).subtracting(disabled)
        guard !rules.isEmpty, let report = try? await InsightsEngine(history: history).evaluate(InsightsRequest(rules: rules), at: now) else { return }
        for finding in ledger.apply(report.findings, at: now) where finding.severity == .critical && finding.status.isOpen && !posted.contains(finding.id) {
            posted.insert(finding.id)
            post("\(finding.rule.title): \(FindingCard.title(finding))", finding.summary, "finding-\(finding.id)")
        }
        // Forget identities the ledger has dropped, so the set stays small.
        posted = posted.intersection(Set(ledger.records.keys))
        if persist {
            InsightsPreferences.notifierLedger = ledger
            InsightsPreferences.posted = posted
        }
    }
}
