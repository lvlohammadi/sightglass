import SightglassEngine
import SightglassInsights
import SwiftUI

/// A module's own findings from the insights rules, for its panel or detail view: one line each
/// with its rule chip; nothing at all when there is none. Reads the shared insights store,
/// which evaluates every five minutes only while some view shows it.
struct PanelFindings: View {
    var model: AppModel
    var rules: Set<FindingRule>

    var body: some View {
        // A rule switched off in Insights shows no finding here either, as it posts no notification.
        let shown = PanelFindings.select(model.insights.report?.findings ?? [], rules: rules, disabled: InsightsPreferences.disabledRules)
        Group {
            if !shown.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Findings").capStyle().padding(.horizontal, 4)
                    ForEach(shown) { f in
                        Button { TimelineFocus.shared.show(f.evidence.range) } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Chip(text: f.rule.title, style: f.severity == .critical ? .crit : .warn)
                                Text(Format.unbreakable(f.summary)).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2)
                                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .onAppear { model.insights.activate() }
        .onDisappear { model.insights.deactivate() }
    }

    /// Open findings of these rules, without those switched off in Insights, most severe first, at most three.
    static func select(_ findings: [Finding], rules: Set<FindingRule>, disabled: Set<FindingRule> = []) -> [Finding] {
        Array(findings.filter { rules.contains($0.rule) && !disabled.contains($0.rule) && $0.status.isOpen }
            .sorted { $0.severity != $1.severity ? $0.severity > $1.severity : $0.episode.end > $1.episode.end }
            .prefix(3))
    }

    /// The rules each module shows.
    static let disk: Set<FindingRule> = [.diskFilling, .idleCost]
    static let memory: Set<FindingRule> = [.leakSuspect, .memoryPressure, .swapGrowth]
}
