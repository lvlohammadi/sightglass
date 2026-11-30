import SightglassEngine
import SwiftUI

/// The playhead's drawn states for `--render`: a graph with a usual-range band and a selected
/// stretch with its actions, and one with a pinned moment. Synthetic values, real views.
final class PanelHistoryGallery: GalleryEntries {
    override class var entries: [GalleryEntry] {
        // The height follows the content; the states are set before the capture (the image
        // renderer never runs onAppear, which left the bars empty and the frame padded).
        [GalleryEntry("panel-history-states", prepare: { _ in
            PanelHistorySample.selected.select(PanelHistorySample.times[78], PanelHistorySample.times[98])
            PanelHistorySample.pinned.toggle(at: PanelHistorySample.times[88])
        }) { context in
            PanelHistorySample(model: context.model).frame(width: 400)
        }]
    }
}

private struct PanelHistorySample: View {
    var model: AppModel
    @MainActor static let selected = GraphPlayhead()
    @MainActor static let pinned = GraphPlayhead()
    @MainActor static let times: [Date] = { let now = Date(); return (0..<120).map { now.addingTimeInterval(Double($0 - 119)) } }()
    private var selected: GraphPlayhead { Self.selected }
    private var pinned: GraphPlayhead { Self.pinned }

    var body: some View {
        let times = Self.times
        let values: [Double?] = (0..<120).map { i in 0.25 + 0.18 * sin(Double(i) / 9) + (i > 80 && i < 95 ? 0.3 : 0) }
        let band = [BandStep(x0: 0, x1: 1, yLow: 0.14, yHigh: 0.42, median: 0.28)]
        VStack(alignment: .leading, spacing: 10) {
            PanelGraph(values: values, color: Tokens.Palette.cpu, range: .live, label: "Sample", times: times, playhead: selected, band: band) // not-localised
            PlayheadBar(playhead: selected, model: model)
            PanelGraph(values: values, color: Tokens.Palette.memory, range: .live, label: "Sample", times: times, playhead: pinned, band: band) // not-localised
            PlayheadBar(playhead: pinned, model: model)
        }
        .padding(14)
    }
}
