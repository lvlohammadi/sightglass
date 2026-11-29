import SightglassHistory
import SwiftUI

/// Timeline (DESIGN 8.2): stacked lanes on one time axis with a playhead, stretch selection,
/// markers and gaps; below, who was using the Mac at the playhead and the events in range.
/// It reads recorded history only while it is open, and only the visible range.
struct TimelineArea: View {
    var model: AppModel
    @State private var vm: TimelineViewModel

    init(model: AppModel, source: (@MainActor () -> (any HistoryQuerying)?)? = nil) {
        self.model = model
        let store = model.historyStore
        _vm = State(initialValue: TimelineViewModel(source: source ?? { store.open(); return store.reader }))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                RewindEntry(model: model)
                Spacer()
                ShareEntry(model: model)
            }
            TimelineContent(vm: vm)
        }
            .onAppear {
                if let focus = TimelineFocus.shared.take() { vm.focus(focus) }
                vm.activate()
            }
            .onChange(of: TimelineFocus.shared.pending) { if let focus = TimelineFocus.shared.take() { vm.focus(focus) } }
            .onDisappear { vm.deactivate() }
    }
}
