import SightglassHistory
import SightglassInsights
import SwiftUI

/// Timeline (DESIGN 8.2): stacked lanes on one time axis with a playhead, stretch selection,
/// markers and gaps; below, who was using the Mac at the playhead and the events in range.
/// It reads recorded history only while it is open, and only the visible range.
struct TimelineArea: View {
    var model: AppModel
    @State private var vm: TimelineViewModel

    /// Renders only: a model already loaded, so the window capture shows the lanes and not
    /// "Reading recorded history…". Every Timeline built while it is set shares it.
    @MainActor static var preloaded: TimelineViewModel?

    init(model: AppModel, source: (@MainActor () -> (any HistoryQuerying)?)? = nil) {
        self.model = model
        let store = model.historyStore
        _vm = State(initialValue: Self.preloaded ?? TimelineViewModel(source: source ?? { store.open(); return store.reader }))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                RewindEntry(model: model)
                Spacer()
                let range = TimelineArea.shareRange(selection: vm.selection, visible: vm.data?.range)
                ShareEntry(model: model, range: range).id(range)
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

    /// What Share shares: the selected stretch, else the visible range, else the last hour.
    static func shareRange(selection: TimeRange?, visible: DateInterval?, now: Date = Date()) -> DateInterval {
        if let selection { return selection.interval }
        if let visible { return visible }
        return DateInterval(start: now.addingTimeInterval(-3_600), end: now)
    }
}
