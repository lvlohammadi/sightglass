import Foundation
import SightglassEngine
import SwiftUI

/// Fixed figures for previews and `--render`.
struct StaticReceiptSource: ReceiptSource {
    var current: ReceiptFigures
    var previous: ReceiptFigures?
    let split: Date

    func figures(for scope: ReceiptUnit.Scope, in span: DateInterval) async throws -> ReceiptFigures {
        if span.start >= split { return current }
        return previous ?? ReceiptFigures(duration: span.duration, coveredSeconds: 0, coreSeconds: .unavailable("Not recorded"),
                                          peakMemoryBytes: .unavailable("Not recorded"), energyWattHours: .unavailable("Not recorded"),
                                          transferredBytes: .unavailable("Not recorded"), writtenBytes: .unavailable("Not recorded"))
    }
}

enum ReceiptPreview {
    static let start = Date(timeIntervalSince1970: 1_800_000_000)
    static let unit = ReceiptUnit(id: "preview", kind: .build, title: "swift build -c release",
                                  span: DateInterval(start: start, duration: 252), previousSpan: DateInterval(start: start.addingTimeInterval(-3_600), duration: 221),
                                  scope: .worktree(path: "/Users/dev/shop", title: "shop"), scopeIsWider: true)
    static let current = ReceiptFigures(duration: 252, coveredSeconds: 252, coreSeconds: .measured(1_412), peakMemoryBytes: .measured(6_871_947_674),
                                        energyWattHours: .measured(2.31), transferredBytes: .unavailable("Per-app network is not reported on this macOS"),
                                        writtenBytes: .measured(1_830_000_000))
    static let previous = ReceiptFigures(duration: 221, coveredSeconds: 221, coreSeconds: .measured(1_196), peakMemoryBytes: .measured(6_012_954_214),
                                         energyWattHours: .measured(1.97), transferredBytes: .unavailable("Per-app network is not reported on this macOS"),
                                         writtenBytes: .measured(1_610_000_000))

    @MainActor static func model(previous: Bool = true) async -> ReceiptModel {
        let model = ReceiptModel(unit: unit, source: StaticReceiptSource(current: current, previous: previous ? Self.previous : nil, split: start))
        await model.load()
        return model
    }

    /// A model already loaded, for synchronous renders.
    @MainActor static func loaded(previous: Bool = true) -> ReceiptModel {
        let model = ReceiptModel(unit: unit, source: StaticReceiptSource(current: current, previous: previous ? Self.previous : nil, split: start))
        model.showPreview(current: current, previous: previous ? Self.previous : nil)
        return model
    }
}

final class ReceiptGallery: GalleryEntries {
    override class var entries: [GalleryEntry] {
        [
            GalleryEntry("feature-receipt-card", frame: .bare) { _ in
                ReceiptView(unit: ReceiptPreview.unit, model: ReceiptPreview.loaded(), style: .card).frame(width: 420).padding(12)
            },
            GalleryEntry("feature-receipt-sheet", frame: .bare) { _ in
                ReceiptView(unit: ReceiptPreview.unit, model: ReceiptPreview.loaded(), style: .sheet).frame(width: 460).padding(12)
            },
        ]
    }
}
