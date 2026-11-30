import Foundation
import Observation
import SightglassEngine
import SightglassHistory
import SightglassInsights
import SwiftUI

// Memory support (DESIGN 7.4, PRD 18.3) as components a panel or detail view places:
// pressure bands behind a graph, a card when something large sits idle, what would free
// memory, and leak suspects beside the owner list.

// MARK: Pressure bands

/// Memory pressure per graph slot from recorded history: 0 normal, 1 warning, 2 critical, nil
/// where nothing was recorded. Loaded only while a view asks for it.
@MainActor @Observable
final class PressureBandsModel {
    private(set) var levels: [Double?] = []

    /// Reads `memory.pressure` for `range` in `slots` equal steps (the highest level of each step).
    func load(_ history: (any HistoryQuerying)?, range: DateInterval, slots: Int) async {
        guard let history, slots > 0, range.duration > 0,
              let result = try? await history.series(.memoryPressure, in: range, step: range.duration / Double(slots)) else {
            levels = []
            return
        }
        levels = PressureBands.slots(result.points.map { ($0.start, $0.maximum) }, range: range, slots: slots)
    }
}

enum PressureBands {
    /// Places points into `slots` equal steps across `range`, keeping each step's highest level.
    static func slots(_ points: [(Date, Double)], range: DateInterval, slots: Int) -> [Double?] {
        var out = [Double?](repeating: nil, count: max(0, slots))
        guard slots > 0, range.duration > 0 else { return out }
        for (start, level) in points {
            let i = Int(start.timeIntervalSince(range.start) / range.duration * Double(slots))
            guard (0..<slots).contains(i) else { continue }
            out[i] = max(out[i] ?? 0, level)
        }
        return out
    }
}

/// Soft vertical bands behind a memory graph where pressure was warning (amber) or critical
/// (red). Put it under the graph in a `ZStack`; it draws nothing where pressure was normal.
struct PressureBandsView: View {
    var levels: [Double?]
    var body: some View {
        ZStack {
            PressureBandShape(levels: levels, at: 1).fill(Tokens.Palette.warn.opacity(0.12))
            PressureBandShape(levels: levels, at: 2).fill(Tokens.Palette.crit.opacity(0.16))
        }
        .accessibilityHidden(true)
    }
}

struct PressureBandShape: Shape {
    var levels: [Double?]
    /// Draw slots whose level rounds to exactly this.
    var at: Int
    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard !levels.isEmpty else { return path }
        let w = rect.width / CGFloat(levels.count)
        for (i, level) in levels.enumerated() where level.map({ Int($0.rounded()) }) == at {
            path.addRect(CGRect(x: rect.minX + CGFloat(i) * w, y: rect.minY, width: w, height: rect.height))
        }
        return path
    }
}

// MARK: What would free memory

/// One way to free memory, with its estimated size.
struct MemoryRelief: Equatable, Identifiable {
    enum Kind: Equatable { case quit, idle, cached }
    var id: String
    var kind: Kind
    var title: String
    /// Estimated bytes freed. Always an estimate: memory shared between processes is counted
    /// in each footprint, and macOS decides what it reclaims.
    var bytes: UInt64

    /// The largest apps by footprint (not macOS itself), what idle runtimes and model servers
    /// hold, and the cached files macOS frees on its own when it needs room.
    static func suggestions(owners: [OwnerUsage], idle: [Finding], cachedBytes: UInt64?, limit: Int = 3) -> [MemoryRelief] {
        var out: [MemoryRelief] = []
        let idleIDs = Set(idle.compactMap { f -> OwnerID? in if case .owner(let o) = f.entity { o.id } else { nil } })
        for f in idle {
            guard case .owner(let o) = f.entity, let held = f.facts.first(where: { $0.unit == .bytes })?.value, held > 0 else { continue }
            out.append(MemoryRelief(id: "idle:\(o.id.key)", kind: .idle, title: String(localized: "Stop \(o.name), idle"), bytes: UInt64(held)))
        }
        let apps = owners.filter { ($0.owner.id.kind == .app || $0.owner.id.kind == .agentSession) && !idleIDs.contains($0.owner.id) && $0.memoryBytes > 0 }
            .sorted { $0.memoryBytes != $1.memoryBytes ? $0.memoryBytes > $1.memoryBytes : $0.owner.name < $1.owner.name }
        for o in apps.prefix(limit) {
            out.append(MemoryRelief(id: "quit:\(o.owner.id.key)", kind: .quit, title: String(localized: "Quit \(o.owner.name)"), bytes: o.memoryBytes))
        }
        if let cached = cachedBytes, cached > 0 {
            out.append(MemoryRelief(id: "cached", kind: .cached, title: String(localized: "Cached files, freed by macOS when needed"), bytes: cached))
        }
        return out
    }
}

/// "What would free memory": each way with its estimated size, marked ≈.
struct FreeMemoryCard: View {
    var model: AppModel
    var body: some View {
        let idle = (model.insights.report?.findings ?? []).filter { $0.rule == .idleCost && $0.status.isOpen }
        let rows = MemoryRelief.suggestions(owners: model.memoryOwners, idle: idle, cachedBytes: model.snapshot?.memory.cachedBytes.value)
        VStack(alignment: .leading, spacing: 6) {
            Text("What would free memory").capStyle()
            if rows.isEmpty { QuietNote(text: String(localized: "Measuring…")) }
            ForEach(rows) { row in
                HStack {
                    Text(row.title).font(Tokens.Typography.body).foregroundStyle(row.kind == .cached ? Tokens.Palette.text2 : Tokens.Palette.text1)
                        .lineLimit(1).truncationMode(.middle)
                    Spacer()
                    // The look's figure face, as every other figure in the panel.
                    Text("≈ " + Format.bytes(row.bytes).panel.text).font(Tokens.Typography.body).monospacedDigit()
                        .fontDesign(Look.current.fontDesign).foregroundStyle(Tokens.Palette.text2)
                }
            }
        }
        .help(String(localized: "Estimates: memory shared between apps is counted in each, and macOS decides what it reclaims."))
        .onAppear { model.insights.activate() }
        .onDisappear { model.insights.deactivate() }
    }
}

// MARK: Idle and leaks

/// A card when a container runtime or model server has held a lot of memory while doing
/// nothing (the insights `idle-cost` rule); nothing at all otherwise.
struct IdleMemoryCard: View {
    var model: AppModel
    var body: some View { PanelFindings(model: model, rules: [.idleCost]) }
}

/// Leak suspects (the insights `leak-suspect` rule) beside the owner list; nothing when none.
struct LeakSuspects: View {
    var model: AppModel
    var body: some View { PanelFindings(model: model, rules: [.leakSuspect]) }
}
