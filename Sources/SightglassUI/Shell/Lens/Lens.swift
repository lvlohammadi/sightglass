import AppKit
import SightglassEngine
import SightglassHistory
import SightglassNetwork
import SwiftUI

/// What Lens says about the app in front. Built from figures the app already holds; pure,
/// so the matching and the verdict are tested without a window.
struct LensSummary: Equatable {
    /// How this moment compares with the app's own last hour (from the in-memory hour).
    enum Verdict: Equatable {
        case usual
        case higher
        case lower
        /// Not among the hour's busiest owners, or not enough of the hour yet.
        case unknown
    }

    var appName: String
    var usage: OwnerUsage?
    /// CPU share of one core per bucket over the last hour, nil where nothing was recorded.
    var hour: [Double?]
    var hourAverage: Double?
    /// Per bucket: whether anything at all was recorded then. The line breaks only where
    /// nothing was (asleep, paused); a bucket where this app had no value is bridged over.
    var recorded: [Bool] = []
    var verdict: Verdict
    /// What "usual" was judged against: this hour of day over the last 7 days (DESIGN.md 15.4),
    /// or, until that much is recorded, the last hour in memory.
    var basis: Basis = .lastHour

    enum Basis: Equatable { case learned, lastHour }

    /// Against the learned band when there is one: above it is higher, below it lower.
    static func verdict(now: Double?, comparison: BaselineComparison?, hour: [Double?]) -> (Verdict, Basis) {
        if now != nil, let comparison {
            switch comparison.position {
            case .above: return (.higher, .learned)
            case .below: return (.lower, .learned)
            case .within: return (.usual, .learned)
            }
        }
        return (verdict(now: now, hour: hour), .lastHour)
    }

    /// The owner the front app belongs to: same bundle first, then same name.
    static func owner(bundlePath: String?, name: String, in owners: [OwnerUsage]) -> OwnerUsage? {
        if let bundlePath, let found = owners.first(where: { $0.owner.bundlePath == bundlePath }) { return found }
        return owners.first { $0.owner.name == name }
    }

    /// Higher when now is above twice the hour's average and at least 10 points of one core
    /// above it; lower below half of it; usual otherwise. Unknown without at least ten
    /// recorded buckets: a verdict needs a baseline.
    static func verdict(now: Double?, hour: [Double?]) -> Verdict {
        let recorded = hour.compactMap { $0 }
        guard let now, recorded.count >= 10 else { return .unknown }
        let average = recorded.reduce(0, +) / Double(recorded.count)
        if now > average * 2, now - average >= 0.10 { return .higher }
        if now < average / 2, average - now >= 0.10 { return .lower }
        return .usual
    }

    static func make(appName: String, bundlePath: String?, owners: [OwnerUsage], window: HistoryWindow?,
                     comparison: BaselineComparison? = nil, now: Date = Date()) -> LensSummary {
        let usage = owner(bundlePath: bundlePath, name: appName, in: owners)
        let layer = usage.flatMap { usage in window?.layers.first { $0.owner.id == usage.owner.id } }
        // The last bucket is left out while it is still filling: an average of a sample or two
        // ends the line in a kink that the next refresh takes back.
        let full = window.map { completeBuckets($0, now: now) } ?? 0
        let hour = Array((layer?.values ?? []).prefix(full))
        let (verdict, basis) = verdict(now: usage?.cpu.value, comparison: comparison, hour: hour)
        return LensSummary(appName: appName, usage: usage, hour: hour, hourAverage: layer?.average,
                           recorded: Array((window?.total.map { $0 != nil } ?? []).prefix(full)), verdict: verdict, basis: basis)
    }

    /// The buckets that have ended by `now`; all of them if the window ended earlier.
    static func completeBuckets(_ window: HistoryWindow, now: Date) -> Int {
        guard window.step > 0 else { return window.buckets }
        let ended = Int((now.timeIntervalSince(window.start) / window.step).rounded(.down))
        return max(0, min(window.buckets, ended))
    }
}

/// The card: the front app's CPU, memory, energy and network now, its last hour, whether
/// that is usual for it, and what it belongs to.
struct LensCard: View {
    let summary: LensSummary
    let icon: NSImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                if let icon { Image(nsImage: icon).resizable().frame(width: 32, height: 32) }
                VStack(alignment: .leading, spacing: 1) {
                    Text(summary.appName).font(.headline).lineLimit(1)
                    Text(belongsTo).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                verdictChip
            }
            if let usage = summary.usage {
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 4) {
                    GridRow {
                        figure(String(localized: "CPU"), usage.cpu.map { Format.cpuPercent($0) + "%" })
                        figure(String(localized: "Memory"), .measured(Format.bytes(usage.memoryBytes).text))
                        figure(String(localized: "Energy"), usage.energyWatts.map { Format.power($0).text })
                        // Live: the network monitor runs while the card is open, and its first rate
                        // arrives a couple of seconds after the card does.
                        let network = OwnerNetwork.merge([usage], sample: OwnerNetworkFeed.shared.latest, privacy: OwnerNetworkFeed.shared.privacy).first?.networkBytesPerSecond
                            ?? usage.networkBytesPerSecond
                        figure(String(localized: "Network"), network.map { Format.rate(bytesPerSecond: $0).text })
                    }
                }
                HourLine(values: summary.hour, recorded: summary.recorded)
                    .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                    .frame(height: 36)
                    .overlay(alignment: .bottomLeading) {
                        if summary.hour.compactMap({ $0 }).isEmpty {
                            Text("Not among this hour's busiest").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                Text(summary.basis == .learned ? String(localized: "Last hour · usual from the last 7 days at this hour") : String(localized: "Last hour"))
                    .font(.caption2).foregroundStyle(.tertiary)
            } else {
                Text("No readable processes").foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(width: 340, alignment: .leading)
    }

    private var belongsTo: String {
        guard let usage = summary.usage else { return "" }
        let kind: String = switch usage.owner.id.kind {
        case .app, .appExtension: String(localized: "App")
        case .agentSession: String(localized: "Coding agent")
        case .containerRuntime: String(localized: "Container runtime")
        case .modelServer: String(localized: "Model server")
        case .process, .other: String(localized: "Process")
        case .system: "macOS"
        }
        return "\(kind) · \(ownerCount(usage))"
    }

    @ViewBuilder private var verdictChip: some View {
        switch summary.verdict {
        case .usual: chip(String(localized: "Usual"), .secondary)
        case .higher: chip(String(localized: "Higher than usual"), .orange)
        case .lower: chip(String(localized: "Lower than usual"), .secondary)
        case .unknown: EmptyView()
        }
    }

    private func chip(_ text: String, _ color: Color) -> some View {
        Text(text).font(.caption.weight(.medium)).foregroundStyle(color)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Capsule().fill(color.opacity(0.12)))
    }

    private func figure(_ label: String, _ reading: Reading<String>) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.caption2).foregroundStyle(.secondary)
            switch reading {
            case .measured(let text): Text(text).font(.body.monospacedDigit())
            case .estimated(let text): Text("≈" + text).font(.body.monospacedDigit())
            case .unavailable(let reason): Text("—").foregroundStyle(.secondary).help(reason)
            }
        }
    }
}

/// The hour as one line, broken only where nothing at all was recorded. A bucket where the
/// app had no value of its own (it was not running, or below the kept owners) is bridged,
/// never drawn as zero. A shape, not a Canvas (AGENTS.md).
struct HourLine: Shape {
    var values: [Double?]
    /// Whether anything was recorded per bucket; empty means "every bucket with a value".
    var recorded: [Bool] = []

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let peak = max(values.compactMap { $0 }.max() ?? 0, 0.01)
        guard values.count > 1 else { return path }
        var drawing = false
        for (i, value) in values.enumerated() {
            let wasRecorded = i < recorded.count ? recorded[i] : value != nil
            if !wasRecorded { drawing = false; continue }
            guard let value else { continue }
            let point = CGPoint(x: rect.minX + rect.width * CGFloat(i) / CGFloat(values.count - 1),
                                y: rect.maxY - rect.height * CGFloat(value / peak))
            if drawing { path.addLine(to: point) } else { path.move(to: point); drawing = true }
        }
        return path
    }
}

/// Opens the card for the app in front, over it, without taking it out of the front: the
/// panel does not activate Sightglass. Esc, a click elsewhere or the shortcut again closes it.
/// The front app comes from `NSWorkspace.frontmostApplication`, which needs no permission.
///
/// Hook in: `AppDelegate.applicationDidFinishLaunching`:
/// `GlobalShortcut.shared.register(.lens) { [weak self] in guard let self else { return }; LensController.shared.toggle(model: self.model) }`
@MainActor
final class LensController {
    static let shared = LensController()
    private var panel: FloatingCard?
    /// The card holds the network monitor's reading while it is open.
    private var readsNetwork = false

    func toggle(model: AppModel) {
        if panel != nil { close(); return }
        guard let app = NSWorkspace.shared.frontmostApplication else { return }
        NetworkPanelModel.shared.activate()
        readsNetwork = true
        let owners = model.snapshot?.attribution?.owners ?? []
        let sampler = model.sampler
        let store = model.historyStore
        store.open()
        let reader = store.reader
        Task { @MainActor in
            let window = await sampler.ownerWindow(.cpu, length: 3_600, end: Date(), buckets: 60)
            // The learned baseline of the app in front, when the store has one for this hour.
            var comparison: BaselineComparison?
            let usage = LensSummary.owner(bundlePath: app.bundleURL?.path, name: app.localizedName ?? "?", in: owners)
            if let reader, let usage, let now = usage.cpu.value {
                let date = Date()
                let base = try? await reader.baseline(.owner(usage.owner.id, .cpuTime), window: .week, asOf: date, timeZone: .current)
                comparison = base?.compare(now, at: date)
            }
            let summary = LensSummary.make(appName: app.localizedName ?? "?", bundlePath: app.bundleURL?.path,
                                           owners: owners, window: window, comparison: comparison)
            self.show(LensCard(summary: summary, icon: app.icon))
        }
    }

    private func show(_ card: LensCard) {
        let panel = FloatingCard(contentRect: NSRect(x: 0, y: 0, width: 340, height: 220), takesFocus: false)
        let hosting = NSHostingView(rootView: card.background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous)))
        hosting.sizingOptions = [.preferredContentSize]
        panel.contentView = hosting
        panel.setContentSize(hosting.fittingSize)
        panel.onEscape = { [weak self] in self?.close() }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        if let visible = screen?.visibleFrame {
            panel.setFrameTopLeftPoint(NSPoint(x: visible.midX - panel.frame.width / 2, y: visible.maxY - 24))
        }
        self.panel = panel
        panel.makeKeyAndOrderFront(nil)
    }

    func close() {
        if readsNetwork { NetworkPanelModel.shared.deactivate(); readsNetwork = false }
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
    }
}

private extension Reading {
    func map<T: Sendable>(_ transform: (Value) -> T) -> Reading<T> {
        switch self {
        case .measured(let v): .measured(transform(v))
        case .estimated(let v): .estimated(transform(v))
        case .unavailable(let reason): .unavailable(reason)
        }
    }
}
