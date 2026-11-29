import SwiftUI

/// Alerts (DESIGN 8.2): the rule list and a sentence-style editor (When … is … for at least …;
/// Then …; But not …), each rule's "would have fired N times in the last 7 days" from the
/// insights module's own evaluator, and the notification preview. Replays run when the area
/// opens and when a rule is saved; nothing runs while it is closed.
struct AlertsArea: View {
    var model: AppModel
    @State private var vm: AlertsViewModel

    init(model: AppModel) {
        self.model = model
        let store = model.historyStore
        _vm = State(initialValue: AlertsViewModel(history: { store.open(); return store.reader }))
    }

    var body: some View {
        AlertsContent(vm: vm)
            .task {
                vm.owners = (model.snapshot?.attribution?.owners ?? []).prefix(12).map(\.owner)
                await vm.refreshBacktests()
            }
    }
}
