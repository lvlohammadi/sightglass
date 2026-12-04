import Foundation
import SightglassEngine
import SightglassHistory
import SwiftUI

/// A moment from recorded history: CPU at about 120 steps, CPU owners and exact stretch totals.
struct HistoryShareSource: ShareSource {
    let reader: any HistoryQuerying
    let cores: Int
    var title = "Sightglass"

    func moment(for range: DateInterval) async throws -> ShareMoment? {
        guard try await reader.hasHistory(in: range) else { return nil }
        let step = max(1, (range.duration / 120).rounded(.up))
        let series = try await reader.series(.cpuTotal, in: range, step: step)
        let share = 1 / Double(max(1, cores))
        let points = series.points.map {
            ShareMoment.Point(start: $0.start, seconds: $0.width, average: $0.average * share, minimum: $0.minimum * share,
                              maximum: $0.maximum * share)
        }
        let owners = try await reader.ownerTotals(.cpuTime, in: range, limit: 5)
        var lines = owners.owners.map { ShareMoment.OwnerLine(name: $0.owner?.name, share: $0.share, coreSeconds: Double($0.sum) / 1e9) }
        if let other = owners.other, other.sum > 0 {
            lines.append(ShareMoment.OwnerLine(name: String(localized: "Other"), share: other.share, coreSeconds: Double(other.sum) / 1e9))
        }
        let cpu = try await reader.totals(.cpuTotal, in: range)
        let energy = try await reader.totals(.systemEnergy, in: range)
        let memory = try await reader.totals(.memoryUsed, in: range)
        var figures: [ShareMoment.Figure] = []
        if let average = cpu.average {
            figures.append(.init(label: String(localized: "CPU average"), text: Format.percent(average * share), unit: "%", estimated: cpu.estimated))
        }
        if let peak = cpu.peak {
            figures.append(.init(label: String(localized: "CPU peak"), text: Format.percent(peak * share), unit: "%", estimated: cpu.estimated))
        }
        if let core = cpu.coreSeconds, cpu.sampleCount > 0 {
            figures.append(.init(label: String(localized: "Core time"), text: Format.duration(seconds: core), unit: "", estimated: cpu.estimated))
        }
        if let wh = energy.wattHours, energy.sampleCount > 0 {
            figures.append(.init(label: String(localized: "Energy"), text: Format.trimmed(wh), unit: "Wh", estimated: energy.estimated))
        }
        if let peak = memory.peak {
            let q = Format.bytes(UInt64(max(0, peak)))
            figures.append(.init(label: String(localized: "Memory peak"), text: q.value, unit: q.unit, estimated: memory.estimated))
        }
        return ShareMoment(title: title, start: range.start, end: range.end, cpu: points, owners: lines, figures: figures,
                           gaps: series.gaps.map { DateInterval(start: $0.start, end: max($0.start, $0.end)) })
    }
}

struct UnavailableShareSource: ShareSource {
    let reason: String
    func moment(for range: DateInterval) async throws -> ShareMoment? { throw StoreError.unavailable(reason) }
}

extension ShareMomentModel {
    /// Sharing a stretch of the app's recorded history.
    static func recorded(_ range: DateInterval, model: AppModel) -> ShareMomentModel {
        model.historyStore.open()
        let cores = model.snapshot?.machine.coreCount ?? ProcessInfo.processInfo.activeProcessorCount
        guard let reader = model.historyStore.reader else {
            return ShareMomentModel(range: range, source: UnavailableShareSource(reason: String(localized: "No recorded history yet")))
        }
        return ShareMomentModel(range: range, source: HistoryShareSource(reader: reader, cores: cores))
    }
}

extension ShareMoment {
    /// A receipt as a moment: its figures, no graph.
    @MainActor static func receipt(_ model: ReceiptModel) -> ShareMoment {
        let figures = model.shownFigures(model.current).compactMap { row -> Figure? in
            if case .unavailable = row.shown.state { return nil }
            return Figure(label: row.label, text: row.shown.text, unit: row.shown.unit, estimated: row.shown.state == .estimated)
        }
        return ShareMoment(title: "\(model.unit.kind.label): \(model.unit.title)", start: model.unit.span.start, end: model.unit.span.end,
                           cpu: [], owners: [], figures: figures, gaps: [])
    }
}

/// Fixed moment for previews, tests and `--render`.
enum SharePreview {
    static func moment() -> ShareMoment {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let points = (0..<120).map { i -> ShareMoment.Point in
            let busy = i >= 40 && i < 70
            let base = busy ? 0.68 : 0.11 + 0.02 * sin(Double(i) / 5)
            return .init(start: start.addingTimeInterval(Double(i) * 30), seconds: 30, average: base, minimum: base * 0.7,
                         maximum: min(1, base * 1.25))
        }
        return ShareMoment(
            title: String(localized: "Build spike"), start: start, end: start.addingTimeInterval(3_600), cpu: points,
            owners: [.init(name: "swift-build", share: 0.58, coreSeconds: 9_100), .init(name: "Xcode", share: 0.17, coreSeconds: 2_650),
                     .init(name: "Safari", share: 0.09, coreSeconds: 1_400), .init(name: "Other", share: 0.16, coreSeconds: 2_500)],
            figures: [.init(label: String(localized: "CPU average"), text: "26", unit: "%", estimated: false),
                      .init(label: String(localized: "CPU peak"), text: "91", unit: "%", estimated: false),
                      .init(label: String(localized: "Core time"), text: "4 h 19 m", unit: "", estimated: false),
                      .init(label: String(localized: "Energy"), text: "18.2", unit: "Wh", estimated: true)],
            gaps: [])
    }
}

final class ShareGallery: GalleryEntries {
    /// Under `--demo`: the demo week's build two hours ago, on the real clock, from the same
    /// history the panels and Timeline read.
    @MainActor static var demoMoment: ShareMoment?

    @MainActor static func loadDemo(_ context: GalleryContext) async {
        guard DemoMode.isOn, demoMoment == nil else { return }
        context.model.historyStore.open()
        guard let reader = context.model.historyStore.reader else { return }
        let now = Date()
        let range = DateInterval(start: now.addingTimeInterval(-150 * 60), end: now.addingTimeInterval(-90 * 60))
        let source = HistoryShareSource(reader: reader, cores: context.model.snapshot?.machine.coreCount ?? 11,
                                        title: String(localized: "Build spike"))
        demoMoment = try? await source.moment(for: range)
    }

    override class var entries: [GalleryEntry] {
        [
            GalleryEntry("feature-share-card", frame: .bare, prepare: { context in await loadDemo(context) }) { _ in
                ShareCard(moment: demoMoment ?? SharePreview.moment())
            },
            GalleryEntry("feature-share-card-hidden-names", frame: .bare, prepare: { context in await loadDemo(context) }) { _ in
                ShareCard(moment: (demoMoment ?? SharePreview.moment()).hidingNames())
            },
        ]
    }
}
