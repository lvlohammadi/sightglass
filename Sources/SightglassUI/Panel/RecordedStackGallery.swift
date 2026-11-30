import SwiftUI

/// `--render --gallery`: a CPU graph at 24 h stacked by owner, with its activity strips, from
/// the demo week (the panels load the same data when the range is picked).
final class RecordedStackGallery: GalleryEntries {
    @MainActor static let series = RecordedSeries()
    @MainActor static let owners = RecordedOwners()

    override class var entries: [GalleryEntry] {
        [GalleryEntry("panel-cpu-stack-24h", galleryOnly: true, prepare: { context in
            series.load([.cpuTotal], range: .day, store: context.model.historyStore)
            owners.load(.cpuTime, band: .cpuTotal, range: .day, store: context.model.historyStore)
            await series.wait()
            await owners.wait()
        }) { context in
            let cores = Double(max(context.model.snapshot?.machine.coreCount ?? 1, 1))
            VStack(alignment: .leading, spacing: 6) {
                PanelGraph(values: series.values(.cpuTotal).map { $0.map { $0 / cores } }, color: Tokens.Palette.cpu, range: .day,
                           label: "CPU use over 24 hours", times: series.times,
                           stack: owners.window.map { OwnerStack(window: $0, scale: 1 / cores) })
                if let window = owners.window {
                    ActivityStrips(window: window, color: Tokens.Palette.cpu, playhead: nil).padding(.horizontal, 6)
                }
            }
            .padding(16)
            .frame(width: 400)
        }]
    }
}
