import SightglassEngine
import SightglassHistory
import SwiftUI

/// Memory: `design/PanelMemory.dc.html`.
struct MemoryPanel: View {
    var model: AppModel
    var coordinator: PanelCoordinator
    @State private var range: GraphRange = .live
    @State private var recorded = RecordedSeries()
    @State private var recordedOwners = RecordedOwners()
    @State private var pressureBands = PressureBandsModel()
    @State private var listMode: OwnerListMode = .apps
    @State private var expanded: Set<OwnerID> = []
    @State private var graphPlayhead = GraphPlayhead()
    @State private var baseline = BaselineLoader()
    @State private var pastProcesses = RecordedProcesses()

    var body: some View {
        let s = model.snapshot
        let m = s?.memory
        PanelFrame(module: .memory, subtitle: m.map { String(localized: "\(Format.bytes($0.totalBytes).text) unified memory") } ?? "", coordinator: coordinator,
                   condition: model.condition(for: .memory), retry: { model.retry() }) {
            hero(m)
            let sec_graph = Group {
                VStack(alignment: .leading, spacing: 6) {
                    SectionTitle(title: range.title) {
                        HStack(spacing: 10) {
                            legend(String(localized: "In use"), Tokens.Palette.memory)
                            legend(String(localized: "Swap"), Tokens.Palette.warn)
                        }
                    }
                    ZStack {
                        let total = Double(max(m?.totalBytes ?? 1, 1))
                        // Amber and red where pressure was warning or critical in the recorded range.
                        if range.isRecorded, !pressureBands.levels.isEmpty {
                            PressureBandsView(levels: pressureBands.levels)
                                .frame(height: 64 * Look.current.graphScale)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .allowsHitTesting(false)
                        }
                        let times = range.isRecorded ? recorded.times : model.history.times
                        PanelGraph(values: range.isRecorded ? recorded.values(.memoryUsed).map { $0.map { $0 / total } } : model.history.memoryUsedFraction,
                                   color: Tokens.Palette.memory, range: range,
                                   label: String(localized: "Memory in use over \(range.spokenSpan)"), times: times, playhead: graphPlayhead,
                                   band: baseline.steps(times: range.sliceTimes(times), ceiling: 1, scale: 1 / total),
                                   stack: range.isRecorded ? recordedOwners.window.map { OwnerStack(window: $0, scale: 1 / total) } : nil,
                                   extras: range.isRecorded ? recorded.extras(.memoryUsed, scale: 1 / total) : nil)
                        SeriesLine(values: range.slice(range.isRecorded ? recorded.values(.swapUsed).map { $0.map { $0 / total } } : swapFractions(m)),
                                   slots: range.slots, ceiling: 1)
                            .stroke(Tokens.Palette.warn, style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round, dash: [3, 2.5]))
                            .frame(height: 64 * Look.current.graphScale)
                            .allowsHitTesting(false)
                        RecordedNote(series: recorded, range: range)
                    }
                    if let window = range == .hour ? model.ownerWindow : (range.isRecorded ? recordedOwners.window : nil) {
                        ActivityStrips(window: window, color: Tokens.Palette.memory, playhead: graphPlayhead.time.map { window.bucket(at: $0) })
                            .padding(.horizontal, 6)
                    }
                    PlayheadBar(playhead: graphPlayhead, model: model)
                }
            }
            let sec_facts = Group {
                KeyValueCard {
                    KeyValueRow(key: String(localized: "Swap used"), value: swapText(m))
                    KeyValueRow(key: String(localized: "Compression"), value: compressionText(m))
                    KeyValueRow(key: String(localized: "Page-ins · page-outs"), value: pagingText(m), note: String(localized: "per second"))
                }
            }
            let sec_owners = Group {
                owners
                // Insights beside the list: a large idle holder, and leak suspects; nothing when none.
                IdleMemoryCard(model: model)
                LeakSuspects(model: model)
            }
            let sec_relief = Group {
                FreeMemoryCard(model: model)
                    .padding(.horizontal, 4)
            }
            // Optional sections in the owner's order (Settings › Menu bar › Module panels).
            ForEach(model.settings.appearance.sections(.memory).visible(.memory), id: \.self) { section in
                switch section {
                case .graph: sec_graph
                case .facts: sec_facts
                case .owners: sec_owners
                case .relief: sec_relief
                default: EmptyView()
                }
            }
        } footer: {
            // Five ranges need the whole row; the panel's own line sits under them.
            VStack(alignment: .leading, spacing: 6) {
                RangeControl(range: $range)
                    .frame(maxWidth: .infinity, alignment: .leading)
                SelfCostLine(cost: s?.selfCost)
            }
        }
        .onChange(of: range, initial: true) { _, new in
            graphPlayhead.reset()
            loadRecorded(new)
            model.requestOwnerWindow(new == .hour ? .memory : nil)
            baseline.load(.series(.memoryUsed), span: new.span, store: model.historyStore)
        }
        .onChange(of: pastInterval) { _, interval in
            if listMode == .processes { pastProcesses.load(.memory, in: interval, store: model.historyStore, limit: Look.current.ownerRows) }
        }
        .onChange(of: listMode) { _, mode in
            pastProcesses.load(.memory, in: mode == .processes ? pastInterval : nil, store: model.historyStore, limit: Look.current.ownerRows)
        }
        // Sideways scroll pans a recorded range; a pinch steps between ranges.
        .onChange(of: graphPlayhead.panOffset) { _, _ in loadRecorded(range) }
        .graphNavigation(range: $range, playhead: graphPlayhead)
        .onDisappear { recorded.clear(); recordedOwners.clear(); model.requestOwnerWindow(nil); graphPlayhead.reset() }
    }

    private var pastInterval: DateInterval? { RecordedProcesses.interval(playhead: graphPlayhead, range: range) }

    /// The recorded range's series and owners, ending `panOffset` before now.
    private func loadRecorded(_ range: GraphRange) {
        let end = Date().addingTimeInterval(graphPlayhead.panOffset)
        recorded.load([.memoryUsed, .swapUsed], range: range, store: model.historyStore, now: end)
        recordedOwners.load(.memory, band: .memoryUsed, range: range, store: model.historyStore, now: end)
        if range.isRecorded {
            let store = model.historyStore
            store.open()
            let interval = DateInterval(start: end.addingTimeInterval(-range.span), end: end)
            Task { await pressureBands.load(store.reader, range: interval, slots: range.slots) }
        }
    }

    private func legend(_ title: String, _ color: Color) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(title)
        }
        .font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2)
    }

    /// The composition as parts of a ring, in the order the legend lists them.
    private func parts(_ m: MemoryVitals?) -> [(name: String, reading: Reading<UInt64>, color: Color)] {
        [(String(localized: "App"), m?.appBytes ?? .unavailable(""), Tokens.Palette.memory),
         (String(localized: "Wired"), m?.wiredBytes ?? .unavailable(""), Tokens.Palette.cpu),
         (String(localized: "Compressed"), m?.compressedBytes ?? .unavailable(""), Tokens.Palette.gpu),
         (String(localized: "Cached"), m?.cachedBytes ?? .unavailable(""), Tokens.Palette.memory.opacity(0.32)),
         (String(localized: "Free"), m?.freeBytes ?? .unavailable(""), Tokens.Palette.card2)]
    }

    /// The memory ring (DESIGN.md 16.3): composition as segments, the used figure inside,
    /// pressure as an outer arc in three zones, swap as a thin inner arc; the legend beside it.
    private func hero(_ m: MemoryVitals?) -> some View {
        let total = Double(max(m?.totalBytes ?? 1, 1))
        let list = parts(m)
        // Free is the track: only the first four parts are drawn as segments.
        let ring = list.prefix(4).map { RingPart(name: $0.name, fraction: Double($0.reading.value ?? 0) / total, color: $0.color) }
        let size: CGFloat = Look.current.isCompact ? 104 : 118
        let spoken = list.map { "\($0.name.lowercased()) \(Shown.bytes($0.reading).inline)" }.joined(separator: ", ")
        return HStack(alignment: .center, spacing: 16) {
            ZStack {
                PressureArc(pressure: m?.pressure.value)
                SegmentedRing(parts: ring, lineWidth: Look.current.isCompact ? 10 : 12) {
                    centre(m)
                }
                .padding(9)
                SwapArc(fraction: swapFraction(m))
                    .padding(9 + (Look.current.isCompact ? 13 : 15))
            }
            .frame(width: size, height: size)
            .accessibilityElement()
            .accessibilityLabel("Memory: \(Shown.bytes(m?.usedBytes ?? .unavailable("")).spoken()) used. \(spoken)")
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    pressureChip(m?.pressure)
                    Spacer()
                }
                ForEach(list.indices, id: \.self) { i in
                    HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 2).fill(list[i].color).frame(width: 8, height: 8)
                            .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(Tokens.Palette.line, lineWidth: i == 4 ? 1 : 0))
                        Text(list[i].name).foregroundStyle(Tokens.Palette.text2)
                        Spacer(minLength: 4)
                        InlineValue(shown: .bytes(list[i].reading))
                    }
                    .font(.system(size: 12))
                }
            }
            .accessibilityHidden(true)
        }
        .padding(.horizontal, 4)
    }

    private func centre(_ m: MemoryVitals?) -> some View {
        VStack(spacing: -1) {
            if let used = m?.usedBytes.value, let total = m?.totalBytes {
                Text(Format.bytes(used).value)
                    .font(Tokens.Typography.figure(Look.current.isCompact ? 22 : 25)).monospacedDigit()
                    .foregroundStyle(Tokens.Palette.memory).contentTransition(.opacity)
                Text("of \(Format.bytes(total).text)")
                    .font(.system(size: 10, weight: .medium)).foregroundStyle(Tokens.Palette.text3)
            } else {
                ValueText(shown: .dash(m?.usedBytes.reason ?? "Starting"), font: Tokens.Typography.mid, size: 20)
            }
        }
    }

    private func swapFraction(_ m: MemoryVitals?) -> Double? {
        guard let m, let used = m.swapUsedBytes.value else { return nil }
        let total = Double(m.swapTotalBytes.value ?? 0)
        return total > 0 ? Double(used) / total : (used == 0 ? 0 : nil)
    }

    private func pressureChip(_ p: Reading<MemoryPressure>?) -> some View {
        switch p?.value {
        case .normal: Chip(text: String(localized: "Normal"), style: .ok)
        case .warning: Chip(text: String(localized: "Pressure"), style: .warn)
        case .critical: Chip(text: String(localized: "Critical"), style: .crit)
        case nil: Chip(text: String(localized: "Pressure —"), style: .plain)
        }
    }

    /// Swap drawn on the same 0...1 scale as memory: used swap over physical memory.
    private func swapFractions(_ m: MemoryVitals?) -> [Double?] {
        let total = Double(max(m?.totalBytes ?? 1, 1))
        return model.history.swapUsedBytes.map { $0.map { $0 / total } }
    }

    private func swapText(_ m: MemoryVitals?) -> Shown {
        guard let m, let used = m.swapUsedBytes.value else { return .dash(m?.swapUsedBytes.reason ?? "") }
        var text = Format.bytes(used).text
        if let growth = m.swapGrowthBytesPerSecond.value, abs(growth) >= 1e5 {
            let rate = Format.rate(bytesPerSecond: growth).text
            text += growth > 0 ? String(localized: " · growing \(rate)") : String(localized: " · shrinking")
        }
        return Shown(text: text)
    }

    private func compressionText(_ m: MemoryVitals?) -> Shown {
        guard let m, let ratio = m.compressionRatio.value, let original = m.compressedOriginalBytes.value,
              let packed = m.compressedBytes.value else { return .dash(String(localized: "Compression figures not reported")) }
        return Shown(text: String(format: "%.1f×", ratio) + String(localized: " · \(Format.bytes(original).text) packed into \(Format.bytes(packed).text)"))
    }

    private func pagingText(_ m: MemoryVitals?) -> Shown {
        guard let m, let ins = m.pageinsPerSecond.value, let outs = m.pageoutsPerSecond.value else {
            return .dash(m?.pageinsPerSecond.reason ?? "")
        }
        return Shown(text: "\(Format.grouped(Int(ins.rounded()))) · \(Format.grouped(Int(outs.rounded())))")
    }

    private var owners: some View {
        VStack(alignment: .leading, spacing: 2) {
            SectionTitle(title: String(localized: "Holding memory")) {
                HintedTrailing {
                    MemoryUnitHint()
                } rest: {
                    OwnerListSwitch(mode: $listMode)
                    Button("All ›") { coordinator.openInWindow(.memory) }
                        .buttonStyle(.plain).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2)
                }
            }
            let rows = Array(model.memoryOwners.prefix(Look.current.ownerRows))
            if listMode == .processes, pastInterval != nil {
                RecordedProcessRows(recorded: pastProcesses, owners: model.memoryOwners, color: Tokens.Palette.memory, limit: Look.current.ownerRows,
                                    shown: { .bytes(.measured(UInt64(max($0, 0)))) })
            } else if listMode == .processes {
                ProcessRows(attribution: model.snapshot?.attribution, measure: .memory, color: Tokens.Palette.memory, limit: Look.current.ownerRows)
                remainderRow(top: Double(max(model.snapshot?.attribution?.processes?.map(\.memoryBytes).max() ?? 1, 1)))
            } else if rows.isEmpty {
                QuietNote(text: String(localized: "Measuring who is holding memory…"))
            } else {
                let top = Double(max(rows.map(\.memoryBytes).max() ?? 1, 1))
                ForEach(rows) { o in
                    ExpandableOwner(id: o.id, expanded: $expanded, attribution: model.snapshot?.attribution, measure: .memory, color: Tokens.Palette.memory) {
                        OwnerRow(owner: o, value: .bytes(.measured(o.memoryBytes)), detail: ownerDetail(o),
                                 fraction: Double(o.memoryBytes) / top, color: Tokens.Palette.memory,
                                 trailingNote: growthNote(o), trend: .memory)
                            .help(model.memoryGrowthMinutes > 0 ? "Change over the last \(model.memoryGrowthMinutes) minutes" : "")
                    }
                }
                let rest = ownersNotListed(rows, in: model.snapshot?.attribution)
                if !rest.isEmpty {
                    let bytes = rest.reduce(UInt64(0)) { $0 + $1.memoryBytes }
                    MoreOwnersRow(count: rest.count, value: .bytes(.measured(bytes)), share: Double(bytes) / Double(max(model.snapshot?.memory.usedBytes.value ?? 1, 1)), color: Tokens.Palette.memory)
                }
                remainderRow(top: top)
            }
        }
        .processList(active: listMode == .processes || !expanded.isEmpty, model: model)
    }

    @ViewBuilder private func remainderRow(top: Double) -> some View {
        if let s = model.snapshot, let r = s.attribution?.remainder, let used = s.memory.usedBytes.value,
           r.memoryBytes.value == nil, let owners = s.attribution?.owners {
            // Footprints count shared memory in every app that maps it, so the rows can pass
            // memory in use; the row says by how much instead of leaving the sum unexplained.
            let rows = owners.reduce(UInt64(0)) { $0 + $1.memoryBytes }
            if rows > used {
                RemainderRow(title: String(localized: "Counted in more than one app"),
                             value: Shown(text: "−\(Format.bytes(rows - used).text)"), share: 0, color: Tokens.Palette.memory,
                             help: String(localized: "The rows add up to more than memory in use because memory two apps share, and the compressed pages each app owns, count in every footprint that includes them. Rows minus this overlap equal memory in use."))
            }
        } else if let s = model.snapshot, let r = s.attribution?.remainder {
            RemainderRow(value: .bytes(r.memoryBytes),
                         share: Double(r.memoryBytes.value ?? 0) / Double(max(s.memory.usedBytes.value ?? 1, 1)),
                         color: Tokens.Palette.memory,
                         help: String(localized: "Memory in use that no row above holds: the kernel, wired memory and processes Sightglass cannot read without elevated access."))
        }
    }

    private func growthNote(_ o: OwnerUsage) -> (String, Chip.Style)? {
        guard let delta = model.memoryGrowth[o.id], abs(delta) >= 100 * 1_048_576 else { return nil }
        let text = Format.bytes(UInt64(abs(delta))).text
        return delta > 0 ? ("+\(text)", .warn) : ("−\(text)", .plain)
    }
}

/// Memory pressure as a thin outer arc in three zones (normal, warning, critical) with a
/// marker in the current zone. Pressure is a state, not a number, so the marker sits mid-zone.
private struct PressureArc: View {
    var pressure: MemoryPressure?

    var body: some View {
        let start = ArcGauge<EmptyView>.startTurn, sweep = ArcGauge<EmptyView>.sweep
        let zones: [(Double, Double, Color)] = [(0, 0.55, Tokens.Palette.ok), (0.57, 0.82, Tokens.Palette.warn), (0.84, 1, Tokens.Palette.crit)]
        GeometryReader { proxy in
            let size = min(proxy.size.width, proxy.size.height)
            let center = CGPoint(x: proxy.size.width / 2, y: proxy.size.height / 2)
            ZStack {
                ForEach(zones.indices, id: \.self) { i in
                    ArcShape(start: start + sweep * zones[i].0, end: start + sweep * zones[i].1, inset: 1.5)
                        .stroke(zones[i].2.opacity(active(i) ? 0.9 : 0.22), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                }
                if let at = marker {
                    Circle().fill(Tokens.Palette.text1)
                        .frame(width: 7, height: 7)
                        .position(pointOnCircle(start + sweep * at, center: center, radius: size / 2 - 1.5))
                }
            }
        }
        .help("Memory pressure: \(pressure?.rawValue ?? "not reported")")
    }

    private func active(_ zone: Int) -> Bool {
        switch pressure {
        case .normal: zone == 0
        case .warning: zone == 1
        case .critical: zone == 2
        case nil: false
        }
    }

    private var marker: Double? {
        switch pressure {
        case .normal: 0.275
        case .warning: 0.695
        case .critical: 0.92
        case nil: nil
        }
    }
}

/// Swap in use as a thin arc inside the ring.
private struct SwapArc: View {
    var fraction: Double?

    var body: some View {
        ZStack {
            Circle().inset(by: 1).stroke(Tokens.Palette.card2, lineWidth: 2)
            if let fraction, fraction > 0 {
                ArcShape(start: 0, end: min(max(fraction, 0.01), 1), inset: 1)
                    .stroke(Tokens.Palette.warn, style: StrokeStyle(lineWidth: 2, lineCap: .round))
            }
        }
        .help(fraction.map { "Swap: \(Format.percent($0))% of the swap files in use" } ?? "Swap not reported")
    }
}
