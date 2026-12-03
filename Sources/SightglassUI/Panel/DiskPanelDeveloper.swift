import SightglassDeveloper
import SightglassEngine
import SightglassInsights
import SightglassPackages
import SwiftUI

/// The startup disk's time until full (DESIGN 7.6): the insights' disk-filling forecast, read when
/// the panel opens. Always a forecast (≈); when no trend is judged, the card says why.
struct DiskTimeLeft: View {
    var model: AppModel
    /// The last forecast read, so a panel opened again (or a render) starts from it.
    @MainActor static var cached: (text: String?, note: String?)?
    @State private var text: String? = DiskTimeLeft.cached?.text
    @State private var note: String? = DiskTimeLeft.cached?.note

    /// Reads the forecast now and keeps it; renders call it before drawing the Disk panel.
    @MainActor static func preload(_ model: AppModel) async {
        cached = await read(model)
    }

    @MainActor private static func read(_ model: AppModel) async -> (text: String?, note: String?) {
        model.historyStore.open()
        guard let reader = model.historyStore.reader else { return (nil, "No recorded history yet.") }
        guard let report = try? await InsightsEngine(history: reader).evaluate(InsightsRequest(rules: [.diskFilling]), at: Date()) else {
            return (nil, "The free-space trend could not be read.")
        }
        return describe(report)
    }

    /// The card's line for a report: the forecast, or why there is none.
    static func describe(_ report: InsightsReport) -> (text: String?, note: String?) {
        if let f = report.findings.first(where: { $0.rule == .diskFilling }),
           let left = f.facts.first(where: { $0.label == "time left" }) {
            return ("Full in ≈ \(Format.duration(seconds: left.value)) at the recent rate", nil)
        }
        if let n = report.notes.first(where: { $0.rule == .diskFilling }) { return (nil, n.text) }
        return (nil, "Free space is not falling; no date is projected.")
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "hourglass").foregroundStyle(Tokens.Palette.disk).accessibilityHidden(true)
            if let text {
                Text(text).foregroundStyle(Tokens.Palette.text1)
            } else {
                Text(note ?? String(localized: "Reading the free-space trend…")).foregroundStyle(Tokens.Palette.text2).lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .font(Tokens.Typography.small)
        .padding(.horizontal, 10).padding(.vertical, 7)
        .card(radius: 10)
        .task {
            let fresh = await Self.read(model)
            Self.cached = fresh
            (text, note) = fresh
        }
    }
}

/// Developer space you can get back: shared caches with a clean command and dependency folders
/// that can be rebuilt, as the Packages area last measured them. Opens Packages.
struct DiskDeveloperSpace: View {
    var model: AppModel
    var open: () -> Void

    /// Bytes per kind, from what is already measured; nil when nothing is. A kind that was never
    /// read (nil), or whose items have no measured size yet, is nil and never 0.
    static func reclaimable(caches: [SharedCache]?, folders: [DependencyFolder]?) -> (caches: UInt64?, folders: UInt64?)? {
        let cleanable = caches?.filter { $0.cleanCommand != nil }
        let c = cleanable?.compactMap { $0.size?.allocatedBytes }
        let rebuildable = folders?.filter { $0.rebuildSource?.canRebuild ?? false }
        let f = rebuildable?.compactMap { $0.size?.exclusiveBytes.value }
        guard !(c ?? []).isEmpty || !(f ?? []).isEmpty else { return nil }
        return (total(c, items: cleanable?.count ?? 0), total(f, items: rebuildable?.count ?? 0))
    }

    /// The sum of the measured sizes; nil when the kind was never read, or has items and none is measured.
    static func total(_ sizes: [UInt64]?, items: Int) -> UInt64? {
        guard let sizes, !(sizes.isEmpty && items > 0) else { return nil }
        return sizes.reduce(0, +)
    }

    /// A kind's bytes for the tooltip: a dash for a kind that was not measured.
    static func part(_ bytes: UInt64?) -> String {
        bytes.map { Format.diskBytes($0).text } ?? "—"
    }

    var body: some View {
        // In demo the same packages data the Packages area shows; otherwise what was last measured.
        let demo = DemoMode.isOn ? DemoFixtures.packagesUpdate(now: Date()) : nil
        // The live app reads caches and folders only in the Packages area: until it has, each is nil.
        let parts = Self.reclaimable(caches: demo?.caches ?? model.packages.value?.caches ?? DiskHoldingsFeed.sharedCaches,
                                     folders: demo?.folders ?? (DiskHoldingsFeed.dependenciesMeasuredAt == nil ? nil : DiskHoldingsFeed.dependencyFolders))
        Button(action: open) {
            HStack(spacing: 8) {
                Image(systemName: "shippingbox").foregroundStyle(Tokens.Palette.text2).accessibilityHidden(true)
                Text("Developer space you can get back").foregroundStyle(Tokens.Palette.text1).lineLimit(1).layoutPriority(1)
                if let parts {
                    Text(Format.diskBytes((parts.caches ?? 0) + (parts.folders ?? 0)).text).monospacedDigit().foregroundStyle(Tokens.Palette.text1)
                        .help("Caches with a clean command \(Self.part(parts.caches)) · rebuildable dependency folders \(Self.part(parts.folders))")
                } else {
                    Text("—").foregroundStyle(Tokens.Palette.text3).help("Not measured yet: open Packages to measure")
                }
                Spacer(minLength: 4)
                Text("Packages ›").foregroundStyle(Tokens.Palette.text2)
            }
            .font(Tokens.Typography.small)
            .padding(.horizontal, 10).frame(height: 30)
            .card(radius: 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
