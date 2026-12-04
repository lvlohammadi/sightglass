import SightglassEngine
import SightglassHistory
import SwiftUI

/// Blocks laid out in rows: two compact module or graph blocks next to each other share a row,
/// as the Overview's vitals cards do; everything else takes the full width.
enum PanelBlockRows {
    struct Row: Identifiable, Equatable {
        var blocks: [PanelBlock]
        var id: UUID { blocks[0].id }
    }

    static func rows(_ blocks: [PanelBlock]) -> [Row] {
        var out: [Row] = []
        var i = 0
        while i < blocks.count {
            let a = blocks[i]
            if pairs(a), i + 1 < blocks.count, pairs(blocks[i + 1]) {
                out.append(Row(blocks: [a, blocks[i + 1]]))
                i += 2
            } else {
                out.append(Row(blocks: [a]))
                i += 1
            }
        }
        return out
    }

    static func pairs(_ block: PanelBlock) -> Bool {
        guard block.size == .compact else { return false }
        switch block.kind {
        case .module, .graph: return true
        default: return false
        }
    }
}

/// The combined panel's content from a layout. Only the blocks in the layout exist as views,
/// so a block that is not there reads nothing.
struct PanelLayoutContent: View {
    var layout: PanelLayout
    var model: AppModel
    var coordinator: PanelCoordinator

    var body: some View {
        ForEach(PanelBlockRows.rows(layout.blocks)) { row in
            if row.blocks.count == 2 {
                HStack(alignment: .top, spacing: 8) {
                    PanelBlockView(block: row.blocks[0], model: model, coordinator: coordinator)
                    PanelBlockView(block: row.blocks[1], model: model, coordinator: coordinator)
                }
            } else {
                PanelBlockView(block: row.blocks[0], model: model, coordinator: coordinator)
            }
        }
    }
}

/// One block.
struct PanelBlockView: View {
    var block: PanelBlock
    var model: AppModel
    var coordinator: PanelCoordinator

    var body: some View {
        switch block.kind {
        case .module(let m): ModuleSummaryBlock(module: m, size: block.size, model: model, coordinator: coordinator)
        case .graph(let g): GraphBlockView(graph: g, size: block.size, model: model)
        case .owners(let o): OwnersBlockView(owners: o, model: model, coordinator: coordinator)
        case .facts(let m): FactsBlockView(module: m, model: model)
        case .finding: FindingBlockView(model: model)
        case .internet: InternetBlockView()
        case .devices: DeviceBatteriesView()
        case .essentials: EssentialsLine(snapshot: model.snapshot)
        case .selfCost: SelfCostBlock(model: model)
        }
    }
}

// MARK: Module summary

private struct ModuleSummaryBlock: View {
    var module: BlockModule
    var size: PanelBlock.Size
    var model: AppModel
    var coordinator: PanelCoordinator

    var body: some View {
        let s = model.snapshot
        let height: CGFloat? = size == .large ? 80 : nil
        switch module {
        case .cpu:
            VitalCard(module: .cpu, title: module.title, note: s.map { "\($0.machine.performanceCores)P + \($0.machine.efficiencyCores)E" } ?? "",
                      shown: .percent(s?.cpu.total ?? .unavailable("Starting")), level: s?.cpu.total.value,
                      sub: s?.cpu.loadAverage.first.map { String(format: "load %.2f", $0) },
                      values: model.history.cpuTotal, color: Tokens.Palette.cpu, coordinator: coordinator, graphHeight: height)
        case .memory:
            VitalCard(module: .memory, title: module.title, chip: Self.pressureChip(s?.memory.pressure),
                      shown: .percent(s?.memory.usedFraction ?? .unavailable("Starting")), level: s?.memory.usedFraction.value,
                      sub: s.flatMap { snap in snap.memory.usedBytes.value.map { "\(Format.bytes($0).text) of \(Format.bytes(snap.memory.totalBytes).text)" } },
                      values: model.history.memoryUsedFraction, color: Tokens.Palette.memory, coordinator: coordinator, graphHeight: height)
        case .gpu:
            VitalCard(module: .cpu, title: module.title, note: s.flatMap { $0.gpu.memoryInUseBytes.value.map { Format.bytes($0).text } } ?? "",
                      shown: .percent(s?.gpu.utilization ?? .unavailable("Starting")), level: s?.gpu.utilization.value, sub: nil,
                      values: model.history.gpu, color: Tokens.Palette.gpu, coordinator: coordinator, graphHeight: height)
        case .network:
            VitalCard(module: .network, title: module.title, note: s?.network.primaryDisplayName ?? "",
                      shown: .rate(s?.network.downBytesPerSecond ?? .unavailable("Starting")),
                      level: s?.network.downBytesPerSecond.value.map(StatusContentBuilder.rateLevel),
                      sub: s.map { "↑ \(Shown.rate($0.network.upBytesPerSecond).inline)" },
                      values: model.history.networkDown, ceiling: nil, color: Tokens.Palette.network, prefix: "↓ ",
                      coordinator: coordinator, graphHeight: height)
        case .disk:
            let boot = s?.disk.bootVolume
            let used: Reading<Double> = boot.map { v in v.totalBytes > 0 ? .measured(1 - Double(v.availableBytes) / Double(v.totalBytes)) : .unavailable("") }
                ?? .unavailable("Reading volume space")
            VitalCard(module: .disk, title: module.title, note: boot?.name ?? "",
                      shown: .percent(used), level: used.value,
                      sub: boot.map { String(localized: "\(Format.diskBytes($0.shownFreeBytes).text) free") },
                      values: model.history.diskWrite, ceiling: nil, color: Tokens.Palette.disk, coordinator: coordinator, graphHeight: height)
        case .power:
            VitalCard(module: .power, title: module.title,
                      shown: .watts(s?.battery.systemPowerWatts ?? .unavailable("Starting")),
                      level: s?.battery.isPresent == true ? s?.battery.chargeFraction.value : nil,
                      sub: s.map { snap in Shown.celsius(snap.thermal.cpuTemperatureCelsius).inline
                          + (snap.battery.isPresent ? " · " + Shown.percent(snap.battery.chargeFraction).inline : "") },
                      values: model.history.systemPowerWatts, ceiling: nil, color: Tokens.Palette.power, coordinator: coordinator, graphHeight: height)
        case .developer, .ai:
            // From the owner rows the engine already has: no store is read for a summary.
            let kinds: Set<OwnerKind> = module == .developer ? [.agentSession, .containerRuntime] : [.modelServer]
            let owners = (s?.attribution?.owners ?? []).filter { kinds.contains($0.owner.id.kind) }
            let cpu: Reading<Double> = s?.attribution == nil ? .unavailable("Measuring") : .measured(owners.compactMap(\.cpu.value).reduce(0, +))
            let count = module == .developer ? owners.filter { $0.owner.id.kind == .agentSession }.map { max($0.sessionCount, 1) }.reduce(0, +) : owners.count
            let containers = owners.contains { $0.owner.id.kind == .containerRuntime }
            let note = module == .developer
                ? DeveloperPanelContent.agents(count) + (containers ? String(localized: " · containers") : "")
                : (count == 1 ? String(localized: "1 model server") : String(localized: "\(count) model servers"))
            // An AI provider incident (provider status is off by default) badges the AI row.
            let incident = module == .ai && AIPanelModel.shared.providers.contains(where: \.needsAttention)
            VitalCard(module: module.module, title: module.title, note: note,
                      chip: incident ? Chip(text: String(localized: "Incident"), style: .warn) : nil,
                      chipHelp: String(localized: "An AI provider's status page reports an incident"),
                      shown: CPUFigures.owner(cpu, cores: s?.machine.coreCount ?? 1, scale: model.settings.cpuScale), level: nil,
                      sub: String(localized: "CPU now"), values: [], color: module == .developer ? Tokens.Palette.cpu : Tokens.Palette.gpu,
                      coordinator: coordinator, graphHeight: 0)
        }
    }

    static func pressureChip(_ p: Reading<MemoryPressure>?) -> Chip? {
        switch p?.value {
        case .normal: Chip(text: String(localized: "Normal"), style: .ok, height: 17)
        case .warning: Chip(text: String(localized: "Pressure"), style: .warn, height: 17)
        case .critical: Chip(text: String(localized: "Critical"), style: .crit, height: 17)
        case nil: nil
        }
    }
}

// MARK: Graph

private struct GraphBlockView: View {
    var graph: GraphBlock
    var size: PanelBlock.Size
    var model: AppModel
    /// Recorded ranges only, loaded while the block is on screen.
    @State private var recorded = RecordedSeries()

    var body: some View {
        let s = model.snapshot
        let total = Double(max(s?.memory.totalBytes ?? 1, 1))
        let cores = Double(max(s?.machine.coreCount ?? 1, 1))
        let (live, ceiling, scale, format) = Self.series(graph.series, history: model.history, total: total, cores: cores)
        let values = graph.range.isRecorded ? recorded.values(graph.series.descriptor).map { $0.map { $0 * scale } } : live
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(graph.series.title).capStyle().lineLimit(1)
                Spacer(minLength: 4)
                Text(graph.range.label).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3)
            }
            .padding(.horizontal, 4)
            PanelGraph(values: values, color: graph.series.module.color, range: graph.range, ceiling: ceiling,
                       height: size == .compact ? 40 : size == .large ? 96 : 60,
                       label: String(localized: "\(graph.series.title) over \(graph.range.spokenSpan)"),
                       times: graph.range.isRecorded ? recorded.times : model.history.times, format: format, style: graph.style)
                .overlay { RecordedNote(series: recorded, range: graph.range) }
        }
        .onAppear { recorded.load([graph.series.descriptor], range: graph.range, store: model.historyStore) }
        .onChange(of: graph) { _, g in recorded.load([g.series.descriptor], range: g.range, store: model.historyStore) }
        .onDisappear { recorded.clear() }
    }

    /// The in-memory series, the graph's ceiling, the factor from recorded display units to the
    /// graph's, and the scrubber's format.
    static func series(_ s: GraphSeries, history h: VitalsHistory, total: Double, cores: Double)
        -> ([Double?], Double?, Double, (Double) -> String) {
        let percent: (Double) -> String = { "\(Format.percent($0))%" }
        // `Format.rate` already carries the unit with its "/s".
        let rate: (Double) -> String = { Format.rate(bytesPerSecond: $0).text }
        switch s {
        case .cpu: return (h.cpuTotal, 1, 1 / cores, percent)
        case .gpu: return (h.gpu, 1, 1, percent)
        case .memory: return (h.memoryUsedFraction, 1, 1 / total, percent)
        case .swap: return (h.swapUsedBytes.map { $0.map { $0 / total } }, 1, 1 / total, percent)
        case .download: return (h.networkDown, nil, 1, rate)
        case .upload: return (h.networkUp, nil, 1, rate)
        case .diskRead: return (h.diskRead, nil, 1, rate)
        case .diskWrite: return (h.diskWrite, nil, 1, rate)
        case .power: return (h.systemPowerWatts, nil, 1, { Format.power($0).text })
        case .temperature: return (h.cpuTemperature, nil, 1, { "\(Int($0.rounded())) °C" })
        }
    }
}

extension BlockModule {
    var color: Color {
        switch self {
        case .cpu, .developer: Tokens.Palette.cpu
        case .gpu, .ai: Tokens.Palette.gpu
        case .memory: Tokens.Palette.memory
        case .network: Tokens.Palette.network
        case .disk: Tokens.Palette.disk
        case .power: Tokens.Palette.power
        }
    }

    var symbol: String {
        switch self {
        case .cpu: "cpu"
        case .gpu: "square.stack.3d.up"
        case .memory: "memorychip"
        case .network: "network"
        case .disk: "internaldrive"
        case .power: "bolt"
        case .developer: "chevron.left.forwardslash.chevron.right"
        case .ai: "sparkles"
        }
    }
}

// MARK: Owners

private struct OwnersBlockView: View {
    var owners: OwnersBlock
    var model: AppModel
    var coordinator: PanelCoordinator
    @State private var expanded: Set<OwnerID> = []
    /// Apps or processes, starting from the block's saved choice.
    @State private var mode: OwnerListMode?

    var body: some View {
        if owners.measure == .network {
            NetworkOwnersBlock(rows: owners.rows)
        } else {
            list
        }
    }

    private var list: some View {
        let s = model.snapshot
        let cores = s?.machine.coreCount ?? 1
        let (rows, measure, color): ([OwnerUsage], ProcessMeasure, Color) = switch owners.measure {
        case .cpu: (model.cpuOwners, .cpu(cores: cores, scale: model.settings.cpuScale), Tokens.Palette.cpu)
        case .memory: (model.memoryOwners, .memory, Tokens.Palette.memory)
        case .energy, .network: (model.energyOwners, .energy, Tokens.Palette.power)
        }
        let shown = Array(rows.prefix(owners.rows))
        let processes = (mode ?? (owners.processes ? .processes : .apps)) == .processes
        let top = max(shown.compactMap { measure.ownerValue($0) }.max() ?? 0, .leastNonzeroMagnitude)
        return VStack(alignment: .leading, spacing: 2) {
            SectionTitle(title: PanelBlock.Kind.owners(OwnersBlock(measure: owners.measure, processes: processes)).title) {
                HintedTrailing {
                    if owners.measure == .cpu { CPUUnitHint(settings: model.settings) }
                    if owners.measure == .memory { MemoryUnitHint() }
                } rest: {
                    OwnerListSwitch(mode: Binding(get: { processes ? .processes : .apps }, set: { mode = $0 }))
                    Button("All ›") { coordinator.openInWindow(.overview) }
                        .buttonStyle(.plain).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2)
                }
            }
            if processes {
                ProcessRows(attribution: s?.attribution, measure: measure, color: color, limit: owners.rows)
            } else if shown.isEmpty {
                QuietNote(text: String(localized: "Measuring…"))
            } else {
                ForEach(shown) { o in
                    ExpandableOwner(id: o.id, expanded: $expanded, attribution: s?.attribution, measure: measure, color: color) {
                        OwnerRow(owner: o, value: Self.value(o, owners.measure, cores: cores, scale: model.settings.cpuScale), detail: ownerDetail(o),
                                 fraction: (measure.ownerValue(o) ?? 0) / top, color: color,
                                 trend: owners.measure == .cpu ? .cpu : owners.measure == .memory ? .memory : .energy)
                    }
                }
            }
        }
        .processList(active: processes || !expanded.isEmpty, model: model)
    }

    static func value(_ o: OwnerUsage, _ m: OwnerMeasureKind, cores: Int, scale: CPUScale) -> Shown {
        switch m {
        case .cpu: CPUFigures.owner(o.cpu, cores: cores, scale: scale)
        case .memory: .bytes(.measured(o.memoryBytes))
        case .energy, .network: .watts(o.energyWatts)
        }
    }
}

/// Apps by network: the network feed's per-app traffic, read only while this block is shown.
private struct NetworkOwnersBlock: View {
    var rows: Int
    @State private var mode: NetworkPanelModel.ListMode = .apps

    var body: some View {
        NetworkTrafficList(model: .shared, mode: $mode, limit: rows)
            .onAppear { NetworkPanelModel.shared.activate() }
            .onDisappear { NetworkPanelModel.shared.deactivate() }
    }
}

// MARK: Facts, finding, internet, essentials, own cost

private struct FactsBlockView: View {
    var module: BlockModule
    var model: AppModel

    var body: some View {
        let s = model.snapshot
        VStack(alignment: .leading, spacing: 4) {
            Text(module.title).capStyle().padding(.horizontal, 4)
            KeyValueCard {
                switch module {
                case .cpu:
                    KeyValueRow(key: String(localized: "Load 1 · 5 · 15 min"),
                                value: s.map { $0.cpu.loadAverage.count == 3
                                    ? Shown(text: $0.cpu.loadAverage.map { String(format: "%.2f", $0) }.joined(separator: " · "))
                                    : .dash("Load average not reported") } ?? .dash(""))
                    KeyValueRow(key: String(localized: "Processes"), value: s?.attribution.map { Shown(text: Format.grouped($0.totalProcessCount)) } ?? .dash("Measuring"))
                    KeyValueRow(key: String(localized: "Uptime"), value: s?.uptimeSeconds.map { Shown(text: Format.duration(seconds: $0)) } ?? .dash("Boot time not reported"))
                case .gpu:
                    KeyValueRow(key: String(localized: "Use"), value: .percent(s?.gpu.utilization ?? .unavailable("")))
                    KeyValueRow(key: String(localized: "Memory in use"), value: Shown.from(s?.gpu.memoryInUseBytes ?? .unavailable("")) { Format.bytes($0).text })
                case .memory:
                    KeyValueRow(key: String(localized: "Swap used"), value: Shown.from(s?.memory.swapUsedBytes ?? .unavailable("")) { Format.bytes($0).text })
                    KeyValueRow(key: String(localized: "Compressed"), value: Shown.from(s?.memory.compressedBytes ?? .unavailable("")) { Format.bytes($0).text })
                    KeyValueRow(key: String(localized: "Cached"), value: Shown.from(s?.memory.cachedBytes ?? .unavailable("")) { Format.bytes($0).text })
                case .network:
                    KeyValueRow(key: String(localized: "Interface"), value: Shown(text: s?.network.primaryDisplayName ?? "—"))
                    KeyValueRow(key: String(localized: "Router"), value: s?.network.router.map { Shown(text: $0) } ?? .dash("No router reported"))
                    KeyValueRow(key: String(localized: "DNS"), value: (s?.network.dnsServers.first).map { Shown(text: $0) } ?? .dash("No DNS servers reported"))
                case .disk:
                    KeyValueRow(key: String(localized: "Startup disk free"),
                                value: s?.disk.bootVolume.map { Shown(text: Format.diskBytes($0.shownFreeBytes).text) } ?? .dash("Reading volume space"))
                    KeyValueRow(key: String(localized: "Read"), value: .rate(s?.disk.readBytesPerSecond ?? .unavailable("")))
                    KeyValueRow(key: String(localized: "Write"), value: .rate(s?.disk.writeBytesPerSecond ?? .unavailable("")))
                case .power:
                    KeyValueRow(key: String(localized: "System power"), value: .watts(s?.battery.systemPowerWatts ?? .unavailable("")))
                    KeyValueRow(key: String(localized: "CPU temperature"), value: .celsius(s?.thermal.cpuTemperatureCelsius ?? .unavailable("")))
                    KeyValueRow(key: String(localized: "Battery"), value: s?.battery.isPresent == true ? .percent(s!.battery.chargeFraction) : .dash("No battery"))
                case .developer:
                    DeveloperFacts(model: model)
                case .ai:
                    AIFacts(model: model)
                }
            }
        }
    }
}

/// Counts from the developer store, which this block activates while it is shown.
private struct DeveloperFacts: View {
    var model: AppModel
    var body: some View {
        let d = model.developer.value
        Group {
            KeyValueRow(key: String(localized: "Agents"), value: d.map { Shown(text: "\($0.agents.count)") } ?? .dash("Reading"))
            KeyValueRow(key: String(localized: "Worktrees"), value: d.map { Shown(text: "\($0.worktrees.count)") } ?? .dash("Reading"))
            KeyValueRow(key: String(localized: "Container runtimes"), value: d.map { Shown(text: "\($0.runtimes.count)") } ?? .dash("Reading"))
        }
        .onAppear { model.developer.activate() }
        .onDisappear { model.developer.deactivate() }
    }
}

/// Counts from the AI store, which this block activates while it is shown.
private struct AIFacts: View {
    var model: AppModel
    var body: some View {
        let a = model.ai.value
        Group {
            // The servers are nil until their first read: a dash until then, not "0".
            KeyValueRow(key: String(localized: "Model servers"), value: a.flatMap { $0.models }.map { Shown(text: "\($0.servers.count)") } ?? .dash("Reading"))
            KeyValueRow(key: String(localized: "Coding tools"), value: a.map { Shown(text: "\($0.usage.filter(\.installed).count)") } ?? .dash("Reading"))
        }
        .onAppear { model.ai.activate() }
        .onDisappear { model.ai.deactivate() }
    }
}

/// The most urgent open finding, or a quiet line when there is none.
private struct FindingBlockView: View {
    var model: AppModel
    var body: some View {
        let finding = (model.insights.report?.findings ?? []).max { ($0.severity == .critical ? 1 : 0) < ($1.severity == .critical ? 1 : 0) }
        VStack(alignment: .leading, spacing: 4) {
            Text("Finding").capStyle().padding(.horizontal, 4)
            if let f = finding {
                Button { TimelineFocus.shared.show(f.evidence.range) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Chip(text: f.rule.title, style: f.severity == .critical ? .crit : .warn)
                        Text(f.summary).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2)
                            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .buttonStyle(.plain)
            } else {
                QuietNote(text: model.insights.report == nil ? String(localized: "Reading history…") : String(localized: "Nothing needs a look"))
            }
        }
        .onAppear { model.insights.activate() }
        .onDisappear { model.insights.deactivate() }
    }
}

/// Router latency, jitter and loss from the network probe, which runs while this block is shown.
private struct InternetBlockView: View {
    var body: some View {
        let feed = NetworkPanelModel.shared
        NetworkQualityCard(quality: feed.quality, latencies: feed.latencies, isActive: feed.isActive, dropsToday: feed.dropsToday, dns: feed.dnsTime)
            .onAppear { feed.activate() }
            .onDisappear { feed.deactivate() }
    }
}

/// Temperature, power, battery and startup disk on one line.
struct EssentialsLine: View {
    var snapshot: Snapshot?

    var body: some View {
        let s = snapshot
        HStack {
            item("thermometer.medium", Shown.celsius(s?.thermal.cpuTemperatureCelsius ?? .unavailable("")).inline, String(localized: "CPU temperature"))
            Spacer()
            item("bolt", Shown.watts(s?.battery.systemPowerWatts ?? .unavailable("")).inline, String(localized: "System power"))
            Spacer()
            if let b = s?.battery, b.isPresent {
                item(b.isCharging.value == true ? "battery.100percent.bolt" : "battery.100percent", level: b.chargeFraction.value,
                     Shown.percent(b.chargeFraction).inline + (b.timeRemainingSeconds.value.map { " · " + (b.timeRemainingSeconds.isEstimated ? "≈" : "") + Format.duration(seconds: $0) } ?? ""),
                     String(localized: "Battery"))
                Spacer()
            }
            item("internaldrive", s?.disk.bootVolume.map { String(localized: "\(Format.diskBytes($0.shownFreeBytes).text) free") } ?? "—", String(localized: "Startup disk"))
        }
        .font(Tokens.Typography.small)
        .foregroundStyle(Tokens.Palette.text1)
        .padding(.horizontal, 4)
    }

    private func item(_ symbol: String, level: Double? = nil, _ text: String, _ spoken: String) -> some View {
        HStack(spacing: 5) {
            LevelSymbol(name: symbol, value: level, state: symbol, color: Tokens.Palette.text3, size: 11, bounces: symbol.hasPrefix("battery"))
            Text(text).monospacedDigit().fontDesign(Look.current.fontDesign)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(spoken): \(text)")
    }
}

/// Rewind, the app's own cost, Why, and the paused chip.
private struct SelfCostBlock: View {
    var model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            RewindEntry(model: model)
            HStack {
                SelfCostLine(cost: model.snapshot?.selfCost)
                Spacer()
                WhyEntry(model: model)
                if model.isPaused { Chip(text: String(localized: "Paused"), style: .plain) }
            }
        }
        .padding(.horizontal, 4)
    }
}
