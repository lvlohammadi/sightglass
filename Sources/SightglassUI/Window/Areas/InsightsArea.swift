import SwiftUI

/// Insights (DESIGN 8.2, 15.3): finding cards with open, resolved and dismissed states, the rules
/// with switches, and "Why" answered by cause chains whose chips open their stretch of the Timeline.
/// Findings come from the insights store, evaluated every five minutes while this area is open.
struct InsightsArea: View {
    var model: AppModel
    @State private var vm: InsightsViewModel

    init(model: AppModel) {
        self.model = model
        let store = model.insights
        let history = model.historyStore
        _vm = State(initialValue: InsightsViewModel(report: { (store.report, store.state) }, history: { history.open(); return history.reader }))
    }

    var body: some View {
        InsightsContent(vm: vm, openTimeline: { TimelineFocus.shared.show($0) })
            .onAppear { model.insights.activate(); vm.sync(); FindingPhrasing.shared.update(vm.shown) }
            .onDisappear { model.insights.deactivate() }
            .onChange(of: model.insights.report?.evaluatedAt) { vm.sync(); FindingPhrasing.shared.update(vm.shown) }
    }
}
