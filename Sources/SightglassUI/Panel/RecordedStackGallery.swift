import Foundation
import SightglassHistory
import SwiftUI

/// `--render --gallery`: a CPU graph at 24 h stacked by owner, with its activity strips, from
/// the demo week (the panels load the same data when the range is picked).
final class RecordedStackGallery: GalleryEntries {
    @MainActor static let series = RecordedSeries()
    @MainActor static let owners = RecordedOwners()
    @MainActor static var summary: StretchSummaryHolder = .init()

    override class var entries: [GalleryEntry] {
        [GalleryEntry("panel-cpu-stack-24h", galleryOnly: true, prepare: { context in
            series.load([.cpuTotal], range: .day, store: context.model.historyStore)
            owners.load(.cpuTime, band: .cpuTotal, range: .day, store: context.model.historyStore)
            await series.wait()
            await owners.wait()
        }) { context in
            let cores = Double(max(context.model.snapshot?.machine.coreCount ?? 1, 1))
            VStack(alignment: .leading, spacing: 6) {
                SectionTitle(title: String(localized: "CPU · last 24 hours")) {
                    Text("100%").font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3)
                }
                PanelGraph(values: series.values(.cpuTotal).map { $0.map { $0 / cores } }, color: Tokens.Palette.cpu, range: .day,
                           label: "CPU use over 24 hours", times: series.times,
                           stack: owners.window.map { OwnerStack(window: $0, scale: 1 / cores) },
                           extras: series.extras(.cpuTotal, scale: 1 / cores))
                GraphTimeAxis(times: series.times)
                if let window = owners.window {
                    ActivityStrips(window: window, color: Tokens.Palette.cpu, playhead: nil).padding(.horizontal, 6)
                }
            }
            .padding(16)
            .frame(width: 400)
        },
         GalleryEntry("panel-stretch-summary", galleryOnly: true, prepare: { context in
            let store = context.model.historyStore
            store.open()
            let end = Date().addingTimeInterval(-3_600)
            summary.stretch = DateInterval(start: end.addingTimeInterval(-2 * 3_600), end: end)
            summary.value = try? await store.reader?.summary(of: summary.stretch, cores: context.model.snapshot?.machine.coreCount ?? 1)
        }) { context in
            StretchSummaryCard(stretch: summary.stretch, model: context.model, preset: summary.value)
                .padding(16)
                .frame(width: 400)
        }]
    }
}

/// The stretch the summary entry draws and what the history said about it.
@MainActor
final class StretchSummaryHolder {
    var stretch = DateInterval(start: Date(), duration: 1)
    var value: SightglassHistory.StretchSummary?
}
