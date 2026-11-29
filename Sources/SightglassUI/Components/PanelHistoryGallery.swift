import SightglassEngine
import SwiftUI

/// The playhead's drawn states for `--render`: a graph with a usual-range band and a selected
/// stretch with its actions, and one with a pinned moment. Synthetic values, real views.
final class PanelHistoryGallery: GalleryEntries {
    override class var entries: [GalleryEntry] {
        [GalleryEntry("panel-history-states", size: CGSize(width: 400, height: 330)) { context in
            PanelHistorySample(model: context.model)
        }]
    }
}

private struct PanelHistorySample: View {
    var model: AppModel
    @State private var selected = GraphPlayhead()
    @State private var pinned = GraphPlayhead()

    var body: some View {
        let now = Date()
        let times = (0..<120).map { now.addingTimeInterval(Double($0 - 119)) }
        let values: [Double?] = (0..<120).map { i in 0.25 + 0.18 * sin(Double(i) / 9) + (i > 80 && i < 95 ? 0.3 : 0) }
        let band = [BandStep(x0: 0, x1: 1, yLow: 0.14, yHigh: 0.42, median: 0.28)]
        VStack(alignment: .leading, spacing: 10) {
            PanelGraph(values: values, color: Tokens.Palette.cpu, range: .live, label: "Sample", times: times, playhead: selected, band: band) // not-localised
            PlayheadBar(playhead: selected, model: model)
            PanelGraph(values: values, color: Tokens.Palette.memory, range: .live, label: "Sample", times: times, playhead: pinned, band: band) // not-localised
            PlayheadBar(playhead: pinned, model: model)
        }
        .padding(14)
        .onAppear {
            selected.select(times[78], times[98])
            pinned.toggle(at: times[88])
        }
    }
}
