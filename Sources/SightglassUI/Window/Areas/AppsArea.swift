import SwiftUI

/// Apps (DESIGN 8.2): the owner table with totals and remainder, Apps | Processes, sort and
/// filter, and an inspector with four small graphs, processes, memberships, the usual range
/// and actions. Live figures come from the engine's snapshot; history only for the selection.
struct AppsArea: View {
    var model: AppModel
    @State private var vm: AppsViewModel

    init(model: AppModel) {
        self.model = model
        let store = model.historyStore
        _vm = State(initialValue: AppsViewModel(snapshot: { model.snapshot }, history: { store.open(); return store.reader }))
    }

    var body: some View {
        AppsContent(vm: vm)
            .onAppear { model.viewerAppeared(); vm.activate() }
            .onDisappear { vm.deactivate(); model.viewerDisappeared() }
    }
}
