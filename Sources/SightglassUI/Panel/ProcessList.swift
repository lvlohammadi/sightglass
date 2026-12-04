import SightglassEngine
import SwiftUI

/// What an owner list shows: one row per app (owner), or one row per process.
enum OwnerListMode: String, CaseIterable, Hashable {
    case apps, processes
    var label: String { self == .apps ? String(localized: "Apps") : String(localized: "Processes") }
}

/// The Apps | Processes switch in an owner list's title.
struct OwnerListSwitch: View {
    @Binding var mode: OwnerListMode

    var body: some View {
        Segmented(options: OwnerListMode.allCases.map { ($0, $0.label, true) }, selection: $mode, label: String(localized: "List"))
            .fixedSize()
    }
}

/// The figure a process list ranks and draws for one resource.
struct ProcessMeasure {
    var resource: OwnerTrends.Resource
    var value: (ProcessUsage) -> Double?
    var shown: (ProcessUsage) -> Shown
    var ownerValue: (OwnerUsage) -> Double?
}

/// Asks the engine for the per-process list while `active`; releases it when inactive or gone.
private struct ProcessListDemand: ViewModifier {
    var active: Bool
    var sampler: Sampler
    @State private var held = false

    func body(content: Content) -> some View {
        content
            .onChange(of: active, initial: true) { _, on in set(on) }
            .onDisappear { set(false) }
    }

    private func set(_ on: Bool) {
        guard on != held else { return }
        held = on
        let sampler = sampler
        Task { await sampler.setProcessListActive(on) }
    }
}

extension View {
    /// Builds `Attribution.processes` only while this view needs it.
    func processList(active: Bool, model: AppModel) -> some View {
        modifier(ProcessListDemand(active: active, sampler: model.sampler))
    }
}

/// Process rows for one resource, busiest first, with a row for the processes not listed, so
/// the rows still add up to the owners' total. `owner` limits the rows to one app's processes
/// (an app row expanded in place).
struct ProcessRows: View {
    var attribution: Attribution?
    var measure: ProcessMeasure
    var color: Color
    var limit: Int
    var owner: OwnerID? = nil
    var trend: Bool = true

    /// The rows to draw, how many processes they leave out, and what those add up to.
    struct Layout {
        var rows: [ProcessUsage]
        var hidden: Int
        var rest: Double
        var top: Double
        /// False when no owner reports the measure (energy this Mac does not report, CPU before
        /// the second sweep): what the hidden processes use is then unknown, not zero.
        var restMeasured = true
    }

    static func layout(_ attribution: Attribution, _ all: [ProcessUsage], measure: ProcessMeasure, limit: Int, owner: OwnerID?) -> Layout {
        let owners = Dictionary(attribution.owners.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let mine = owner.map { id in all.filter { $0.ownerID == id } } ?? all
        let rows = Array(mine.sorted { (measure.value($0) ?? -1) > (measure.value($1) ?? -1) }.prefix(limit))
        // The owners' total, not the listed processes': the engine's list may be capped.
        let total = owner.map { owners[$0].flatMap(measure.ownerValue) ?? 0 }
            ?? attribution.owners.compactMap(measure.ownerValue).reduce(0, +)
        let count = owner.map { owners[$0]?.processCount ?? mine.count } ?? attribution.owners.map(\.processCount).reduce(0, +)
        let listed = rows.compactMap(measure.value).reduce(0, +)
        let measured = owner.map { owners[$0].flatMap(measure.ownerValue) != nil }
            ?? attribution.owners.contains { measure.ownerValue($0) != nil }
        return Layout(rows: rows, hidden: max(count - rows.count, 0), rest: max(total - listed, 0),
                      top: max(rows.compactMap(measure.value).max() ?? 0, .leastNonzeroMagnitude), restMeasured: measured)
    }

    /// What the "more processes" row shows: the rest in the list's own format, or, when the
    /// measure is not reported, the dash the rows themselves show with its reason. Never a zero.
    static func restShown(_ layout: Layout, measure: ProcessMeasure) -> Shown {
        guard layout.restMeasured else {
            return layout.rows.map(measure.shown).first(where: \.isUnavailable) ?? .dash("")
        }
        return measure.shown(OtherProcessesRow.carrier(layout.rest))
    }

    var body: some View {
        if let attribution, let all = attribution.processes {
            let owners = Dictionary(attribution.owners.map { ($0.id, $0.owner) }, uniquingKeysWith: { a, _ in a })
            let layout = Self.layout(attribution, all, measure: measure, limit: limit, owner: owner)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(layout.rows) { p in
                    PanelProcessRow(process: p, owner: owners[p.ownerID], value: measure.shown(p),
                               fraction: (measure.value(p) ?? 0) / layout.top, color: color,
                               trend: trend ? ProcessTrends.shared.trend(measure.resource, p.pid) : nil)
                }
                if layout.hidden > 0 {
                    OtherProcessesRow(count: layout.hidden, value: Self.restShown(layout, measure: measure),
                                      fraction: min(layout.rest / layout.top, 1), color: color)
                }
            }
        } else {
            QuietNote(text: String(localized: "Listing processes…"))
        }
    }
}

/// One process: the owning app's icon, name, pid, figure, trend and share bar.
struct PanelProcessRow: View {
    var process: ProcessUsage
    var owner: Owner?
    var value: Shown
    var fraction: Double
    var color: Color
    var trend: [OwnerTrends.Point]?

    var body: some View {
        PanelProcessRowContent(process: process, owner: owner, value: value, fraction: fraction, color: color, trend: trend)
            .equatable()
    }
}

private struct PanelProcessRowContent: View, Equatable {
    var process: ProcessUsage
    var owner: Owner?
    var value: Shown
    var fraction: Double
    var color: Color
    var trend: [OwnerTrends.Point]?

    var body: some View {
        HStack(spacing: 9) {
            Group {
                if let owner { OwnerIcon(owner: owner, size: 20) } else { SymbolTile(symbol: "terminal", size: 20) }
            }
            .frame(width: 26)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    ViewThatFits(in: .horizontal) {
                        Text("\(Text(process.name).font(Tokens.Typography.h3).foregroundStyle(Tokens.Palette.text1))\(Text(" · \(process.pid)").font(.system(size: 12, weight: .medium)).foregroundStyle(Tokens.Palette.text3))")
                            .lineLimit(1)
                        Text(process.name).font(Tokens.Typography.h3).foregroundStyle(Tokens.Palette.text1).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer(minLength: 6)
                    if let trend {
                        MiniTrend(points: trend, color: color).frame(width: 44, height: 14).help("Last minute")
                    }
                    InlineValue(shown: value).font(Tokens.Typography.small).lineLimit(1).fixedSize()
                }
                ShareBar(fraction: fraction, color: color)
            }
        }
        .padding(.vertical, Look.current.rowPadding)
        .padding(.horizontal, 6)
        .help(owner.map { "\(process.name), process \(process.pid) of \($0.name)" } ?? "\(process.name), process \(process.pid)")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(process.name), process \(process.pid)\(owner.map { ", \($0.name)" } ?? ""), \(value.spoken())")
    }
}

/// The processes a list leaves out, as one row, so the list adds up.
private struct OtherProcessesRow: View {
    var count: Int
    var value: Shown
    var fraction: Double
    var color: Color

    var body: some View {
        HStack(spacing: 9) {
            SymbolTile(symbol: "ellipsis", size: 20).frame(width: 26)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(count == 1 ? "1 more process" : "\(count) more processes")
                        .font(Tokens.Typography.h3).foregroundStyle(Tokens.Palette.text2).lineLimit(1)
                    Spacer(minLength: 6)
                    InlineValue(shown: value).font(Tokens.Typography.small).lineLimit(1).fixedSize()
                }
                ShareBar(fraction: fraction, color: color.opacity(0.5))
            }
        }
        .padding(.vertical, Look.current.rowPadding)
        .padding(.horizontal, 6)
        .accessibilityElement(children: .combine)
    }

    /// A process carrying the remainder in every figure, so the list's own formatter draws it.
    static func carrier(_ value: Double) -> ProcessUsage {
        ProcessUsage(pid: 0, name: "", ownerID: OwnerID(kind: .other, key: ""), cpu: .measured(value),
                     memoryBytes: UInt64(max(value, 0)), energyWatts: .measured(value),
                     diskReadBytesPerSecond: .measured(value), diskWriteBytesPerSecond: .measured(0), threadCount: 0)
    }
}

/// An app row that opens in place to its processes.
struct ExpandableOwner<Row: View>: View {
    var id: OwnerID
    @Binding var expanded: Set<OwnerID>
    var attribution: Attribution?
    var measure: ProcessMeasure
    var color: Color
    @ViewBuilder var row: Row

    var body: some View {
        let open = expanded.contains(id)
        VStack(alignment: .leading, spacing: 0) {
            row
                .contentShape(Rectangle())
                .onTapGesture {
                    if open { expanded.remove(id) } else { expanded.insert(id) }
                }
                .accessibilityAddTraits(.isButton)
                .accessibilityHint(open ? "Hides its processes" : "Shows its processes")
            if open {
                ProcessRows(attribution: attribution, measure: measure, color: color, limit: 6, owner: id, trend: false)
                    .padding(.leading, 22)
            }
        }
    }
}

extension ProcessMeasure {
    static func cpu(cores: Int, scale: CPUScale) -> ProcessMeasure {
        ProcessMeasure(resource: .cpu, value: { $0.cpu.value }, shown: { CPUFigures.owner($0.cpu, cores: cores, scale: scale) },
                       ownerValue: { $0.cpu.value })
    }
    static var memory: ProcessMeasure { ProcessMeasure(resource: .memory, value: { Double($0.memoryBytes) }, shown: { .bytes(.measured($0.memoryBytes)) },
                                       ownerValue: { Double($0.memoryBytes) }) }
    static var energy: ProcessMeasure { ProcessMeasure(resource: .energy, value: { $0.energyWatts.value }, shown: { .watts($0.energyWatts) },
                                       ownerValue: { $0.energyWatts.value }) }
    static var disk: ProcessMeasure { ProcessMeasure(
        resource: .disk,
        value: { p in p.diskReadBytesPerSecond.value.map { $0 + (p.diskWriteBytesPerSecond.value ?? 0) } },
        shown: { Shown.rate($0.diskReadBytesPerSecond.combined(with: $0.diskWriteBytesPerSecond, +)) },
        ownerValue: { o in o.diskReadBytesPerSecond.value.map { $0 + (o.diskWriteBytesPerSecond.value ?? 0) } }) }
}
