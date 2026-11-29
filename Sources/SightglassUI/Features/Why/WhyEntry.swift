import SightglassInsights
import SwiftUI

/// "Why" in the Overview panel (DESIGN 15.3): one control that opens the current explanation.
/// Opening it asks "slow" and "hot" at once (the questions a glance at the panel raises); the
/// other two are a click away. Chips open their stretch of the Timeline. Nothing is read
/// until it opens.
struct WhyEntry: View {
    @State private var vm: InsightsViewModel
    @State private var open = false
    /// The image renderer cannot draw a popover anchor; a snapshot shows the button alone.
    @Environment(\.isSnapshot) private var isSnapshot

    init(model: AppModel) {
        let history = model.historyStore
        _vm = State(initialValue: InsightsViewModel(report: { (nil, .idle) }, history: { history.open(); return history.reader }, persist: false))
    }

    var body: some View {
        if isSnapshot {
            // The borderless button is drawn by AppKit, which the image renderer cannot draw.
            Label("Why?", systemImage: "questionmark.bubble").font(Tokens.Typography.smallSemibold)
                .foregroundStyle(Tokens.Palette.accentText)
        } else {
            button.popover(isPresented: $open, arrowEdge: .bottom) { popover }
        }
    }

    private var button: some View {
        Button { open.toggle() } label: {
            Label("Why?", systemImage: "questionmark.bubble").font(Tokens.Typography.smallSemibold)
        }
        .buttonStyle(.borderless)
        .help("Why is it slow, hot, draining or filling?")
    }

    private var popover: some View {
        Group {
            WhyControl(vm: vm, openTimeline: { range in open = false; TimelineFocus.shared.show(range) })
                .frame(width: 520)
                .padding(8)
                .task { await WhyEntry.askCurrent(vm) }
        }
    }

    /// The current explanation: slow and hot, answered fresh each time the control opens.
    static func askCurrent(_ vm: InsightsViewModel) async {
        await vm.ask(.slow)
        await vm.ask(.hot)
    }
}
