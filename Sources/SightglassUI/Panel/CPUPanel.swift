import SightglassEngine
import SightglassHistory
import SwiftUI

/// CPU and GPU: `design/PanelCPU.dc.html`.
struct CPUPanel: View {
    var model: AppModel
    var coordinator: PanelCoordinator
    @State private var range: GraphRange = LaunchOptions.initialRange
    @State private var playhead: Int?
    @State private var pinned = false
    @State private var recorded = RecordedSeries()
    @State private var listMode: OwnerListMode = .apps
    @State private var expanded: Set<OwnerID> = []
    @State private var graphPlayhead = GraphPlayhead()
    @State private var baseline = BaselineLoader()
    @State private var pastProcesses = RecordedProcesses()

    var body: some View {
        let s = model.snapshot
        let machine = s?.machine
        PanelFrame(module: .cpu, subtitle: machine.map { "\($0.shortChip) · \($0.performanceCores) performance + \($0.efficiencyCores) efficiency" } ?? "",
                   coordinator: coordinator) {
            headline(s)
            // Optional sections in the owner's order (Settings › Menu bar › Module panels).
            ForEach(model.settings.appearance.sections(.cpu).visible(.cpu), id: \.self) { section in
                switch section {
                case .graph: graphSection(s)
                case .cores: cores(s)
                case .facts: facts(s)
                case .owners: owners(s)
                case .gpu: gpu(s)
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
            playhead = nil; pinned = false
            graphPlayhead.reset()
            model.requestOwnerWindow(new == .hour ? .cpu : nil)
            recorded.load([.cpuTotal, .gpuUtilization], range: new, store: model.historyStore)
            baseline.load(.series(.cpuTotal), span: new.span, store: model.historyStore)
        }
        .onChange(of: pastInterval) { _, interval in
            if listMode == .processes { pastProcesses.load(.cpuTime, in: interval, store: model.historyStore, limit: Look.current.ownerRows) }
        }
        .onChange(of: listMode) { _, mode in
            pastProcesses.load(.cpuTime, in: mode == .processes ? pastInterval : nil, store: model.historyStore, limit: Look.current.ownerRows)
        }
        .onDisappear { model.requestOwnerWindow(nil); recorded.clear(); graphPlayhead.reset() }
        .processList(active: listMode == .processes || !expanded.isEmpty, model: model)
    }

    @ViewBuilder private func graphSection(_ s: Snapshot?) -> some View {
        if range.isRecorded {
            let cores = Double(max(s?.machine.coreCount ?? 1, 1))
            PanelGraph(values: recorded.values(.cpuTotal).map { $0.map { $0 / cores } }, color: Tokens.Palette.cpu, range: range,
                       label: String(localized: "CPU use over \(range.spokenSpan)"), times: recorded.times, playhead: graphPlayhead,
                       band: baseline.steps(times: recorded.times, ceiling: 1, scale: 1 / cores))
                .overlay { RecordedNote(series: recorded, range: range) }
            PlayheadBar(playhead: graphPlayhead, model: model)
        } else if range == .live || model.ownerWindow == nil {
            let cores = Double(max(s?.machine.coreCount ?? 1, 1))
            PanelGraph(values: model.history.cpuTotal, color: Tokens.Palette.cpu, range: range,
                       label: String(localized: "CPU use over \(range.spokenSpan), now \(Shown.percent(s?.cpu.total ?? .unavailable("")).spoken())"),
                       times: model.history.times, playhead: graphPlayhead,
                       band: baseline.steps(times: range.sliceTimes(model.history.times), ceiling: 1, scale: 1 / cores))
            PlayheadBar(playhead: graphPlayhead, model: model)
        } else if let window = model.ownerWindow {
            history(window, cores: s?.machine.coreCount ?? 1)
        }
    }

    /// The past stretch the process list shows: the 1 h graph's pinned bucket, the other
    /// graphs' pinned moment or selection, or the chosen range; nil for now.
    private var pastInterval: DateInterval? {
        if range == .hour, pinned, let playhead, let window = model.ownerWindow {
            return DateInterval(start: window.time(ofBucket: playhead).addingTimeInterval(-window.step / 2), duration: window.step)
        }
        return RecordedProcesses.interval(playhead: graphPlayhead, range: range)
    }

    /// The last hour stacked by owner, with a playhead and one activity strip per owner.
    private func history(_ window: HistoryWindow, cores: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HistoryGraph(window: window, color: Tokens.Palette.cpu, ceiling: Double(max(cores, 1)), playhead: $playhead, pinned: $pinned)
                .frame(height: 72 * Look.current.graphScale)
                .padding(6)
                .background(Tokens.Palette.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            ActivityStrips(window: window, color: Tokens.Palette.cpu, playhead: playhead)
                .padding(.horizontal, 6)
            if pinned {
                HStack {
                    Spacer()
                    Button("Now") { playhead = nil; pinned = false }
                        .buttonStyle(.plain).font(Tokens.Typography.smallSemibold).foregroundStyle(Tokens.Palette.accentText)
                        .keyboardShortcut(.cancelAction)
                }
            }
        }
    }

    /// What the hero shows: now, the average of the range, or the moment under the playhead.
    private func heroFigure(_ s: Snapshot?) -> Reading<Double> {
        if range.isRecorded, let s {
            let cores = Double(max(s.machine.coreCount, 1))
            let values = recorded.values(.cpuTotal).compactMap { $0 }
            return values.isEmpty ? .unavailable("Nothing recorded in this range yet") : .measured(values.reduce(0, +) / Double(values.count) / cores)
        }
        guard range != .live, let window = model.ownerWindow, let s else { return s?.cpu.total ?? .unavailable("Starting") }
        let cores = Double(max(s.machine.coreCount, 1))
        if let playhead {
            return window.total[playhead].map { .measured($0 / cores) } ?? .unavailable("Nothing was recorded at that time")
        }
        let values = window.total.compactMap { $0 }
        return values.isEmpty ? .unavailable("Nothing recorded in this range yet") : .measured(values.reduce(0, +) / Double(values.count) / cores)
    }

    /// The highest CPU total of the last hour in the history copy, for the gauge's peak tick.
    private var hourPeak: Double? { model.history.cpuTotal.compactMap { $0 }.max() }

    private func headline(_ s: Snapshot?) -> some View {
        let hero = heroFigure(s)
        let size: CGFloat = Look.current.isCompact ? 92 : 108
        return HStack(alignment: .center, spacing: 16) {
            ArcGauge(value: hero.value, peak: hourPeak, color: Tokens.Palette.cpu, lineWidth: Look.current.isCompact ? 7 : 8,
                     estimated: hero.isEstimated) {
                VStack(spacing: 0) {
                    ValueText(shown: .percent(hero), font: Tokens.Typography.figure(Look.current.isCompact ? 26 : 30), size: 30,
                              tracking: -0.6, color: Tokens.Palette.cpu)
                    if let s, let busy = CPUFigures.busyCores(s.cpu.total, cores: s.machine.coreCount) {
                        Text(busy.replacingOccurrences(of: " cores", with: ""))
                            .font(.system(size: 10, weight: .medium)).foregroundStyle(Tokens.Palette.text3).monospacedDigit()
                            .help(CPUFigures.scaleHelp(model.settings.cpuScale, cores: s.machine.coreCount))
                    }
                }
                .offset(y: 3)
            }
            .frame(width: size, height: size)
            .help(hourPeak.map { "Peak in the last hour: \(Format.percent($0))%" } ?? "")
            VStack(alignment: .leading, spacing: 9) {
                statBar(String(localized: "User"), s?.cpu.user, color: Tokens.Palette.cpu)
                statBar(String(localized: "System"), s?.cpu.system, color: Tokens.Palette.cpu.opacity(0.6))
                statBar(String(localized: "Idle"), s?.cpu.idle, color: Tokens.Palette.text3, quiet: true)
            }
        }
        .padding(.horizontal, 4)
    }

    /// A label, its figure, and a bar of the same share.
    private func statBar(_ title: String, _ reading: Reading<Double>?, color: Color, quiet: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).capStyle()
                Spacer()
                InlineValue(shown: .percent(reading ?? .unavailable("")), color: quiet ? Tokens.Palette.text2 : Tokens.Palette.text1)
                    .font(Tokens.Typography.h3)
            }
            ShareBar(fraction: reading?.value ?? 0, color: color, height: 5)
        }
        .accessibilityElement(children: .combine)
    }

    private func cores(_ s: Snapshot?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionTitle(title: String(localized: "Cores")) {
                Text("P \(Shown.percent(s?.cpu.performanceAverage ?? .unavailable("")).inline) · E \(Shown.percent(s?.cpu.efficiencyAverage ?? .unavailable("")).inline)")
                    .font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2).monospacedDigit()
                    .fontDesign(Look.current.fontDesign)
                    .help("Cluster frequency is not read yet; it needs a costlier counter that runs only while this panel is open.")
            }
            CoreMap(cores: s?.cpu.cores ?? [], performanceFrequency: s?.cpu.performanceFrequencyHz ?? .unavailable(""),
                    efficiencyFrequency: s?.cpu.efficiencyFrequencyHz ?? .unavailable(""))
        }
    }

    private func facts(_ s: Snapshot?) -> some View {
        KeyValueCard {
            let load = s?.cpu.loadAverage ?? []
            KeyValueRow(key: "Load 1 · 5 · 15 min",
                        value: load.count == 3 ? Shown(text: load.map { String(format: "%.2f", $0) }.joined(separator: " · ")) : .dash("Load average not reported"))
            if let a = s?.attribution {
                KeyValueRow(key: "Processes · threads",
                            value: Shown(text: "\(Format.grouped(a.totalProcessCount)) · \(Format.grouped(a.threadCount))"))
                    .help("Threads are counted for your own processes; other users' processes need the optional helper.")
            } else {
                KeyValueRow(key: "Processes · threads", value: .dash("Waiting for a second process sample"))
            }
            KeyValueRow(key: "Temperature · thermal state",
                        value: Shown(text: "\(Shown.celsius(s?.thermal.cpuTemperatureCelsius ?? .unavailable("")).inline) · \(s?.thermal.pressure.value?.rawValue ?? "—")"))
            KeyValueRow(key: "CPU power", value: .dash("This Mac does not report CPU power to apps on macOS 27"))
            KeyValueRow(key: "Uptime", value: s?.uptimeSeconds.map { Shown(text: Format.duration(seconds: $0)) } ?? .dash("Boot time not reported"))
        }
    }

    private func owners(_ s: Snapshot?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            SectionTitle(title: String(localized: "Using the CPU")) {
                OwnerListSwitch(mode: $listMode)
                Button("All ›") { coordinator.openInWindow(.cpu) }
                    .buttonStyle(.plain).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2)
            }
            let rows = rowsForRange()
            let measure = ProcessMeasure.cpu(cores: s?.machine.coreCount ?? 1, scale: model.settings.cpuScale)
            if listMode == .processes, pastInterval != nil {
                RecordedProcessRows(recorded: pastProcesses, owners: model.cpuOwners, color: Tokens.Palette.cpu, limit: Look.current.ownerRows,
                                    shown: { CPUFigures.owner(.measured($0), cores: s?.machine.coreCount ?? 1, scale: model.settings.cpuScale) })
            } else if listMode == .processes {
                ProcessRows(attribution: s?.attribution, measure: measure, color: Tokens.Palette.cpu, limit: Look.current.ownerRows)
                remainder(s, top: max(s?.attribution?.processes?.compactMap(\.cpu.value).max() ?? 1, 0.25))
            } else if rows.isEmpty {
                QuietNote(text: String(localized: "Measuring who is using the CPU…"))
            } else {
                let top = max(rows.compactMap(\.cpu.value).max() ?? 1, 0.25)
                ForEach(rows) { o in
                    ExpandableOwner(id: o.id, expanded: $expanded, attribution: s?.attribution, measure: measure, color: Tokens.Palette.cpu) {
                        OwnerRow(owner: o, value: CPUFigures.owner(o.cpu, cores: s?.machine.coreCount ?? 1, scale: model.settings.cpuScale),
                                 detail: ownerDetail(o), fraction: (o.cpu.value ?? 0) / top, color: Tokens.Palette.cpu,
                                 trend: range == .live ? .cpu : nil)
                    }
                }
                if range == .live {
                    let rest = model.cpuOwners.dropFirst(rows.count)
                    let restCPU = rest.compactMap(\.cpu.value).reduce(0, +)
                    if !rest.isEmpty {
                        MoreOwnersRow(count: rest.count, value: CPUFigures.owner(.measured(restCPU), cores: s?.machine.coreCount ?? 1, scale: model.settings.cpuScale),
                                      share: restCPU / max(s?.attribution?.busyCores.value ?? 0, 0.001), color: Tokens.Palette.cpu)
                    }
                    remainder(s, top: top)
                }
            }
        }
    }

    /// Owners now, over the range by average, or at the playhead's moment.
    private func rowsForRange() -> [OwnerUsage] {
        guard range != .live, let window = model.ownerWindow else { return Array(model.cpuOwners.prefix(Look.current.ownerRows)) }
        let ranked: [(owner: Owner, value: Double)] = playhead.map { window.ranking(at: $0) }
            ?? window.layers.map { ($0.owner, $0.average) }
        return ranked.prefix(Look.current.ownerRows).map { item in
            var u = OwnerUsage.empty(owner: item.owner)
            u.cpu = .measured(item.value)
            return u
        }
    }

    @ViewBuilder private func remainder(_ s: Snapshot?, top: Double) -> some View {
        if let s, let r = s.attribution?.remainder {
            RemainderRow(value: CPUFigures.owner(r.cpu, cores: s.machine.coreCount, scale: model.settings.cpuScale),
                         share: (r.cpu.value ?? 0) / max(s.attribution?.busyCores.value ?? 0, 0.001), color: Tokens.Palette.cpu,
                         help: "CPU used by processes of other accounts that apps cannot read without elevated access: WindowServer, Spotlight, the kernel and macOS services. It is the measured total minus every app above, not a guess; short-lived processes that exit between two samples are rare and small next to it.")
        }
    }

    private func gpu(_ s: Snapshot?) -> some View {
        let use = s?.gpu.utilization ?? .unavailable("")
        return HStack(spacing: 12) {
            ArcGauge(value: use.value, peak: model.history.gpu.compactMap { $0 }.max(), color: Tokens.Palette.gpu, lineWidth: 4.5) {
                LevelSymbol(name: "rectangle.3.group", value: nil, state: 0, color: Tokens.Palette.gpu, size: 11, bounces: false)
            }
            .frame(width: 44, height: 44)
            .help("macOS reports GPU use for the whole machine, not per app.")
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text("GPU").font(Tokens.Typography.h3).foregroundStyle(Tokens.Palette.text1)
                    Spacer()
                    InlineValue(shown: .percent(use)).font(Tokens.Typography.h3)
                    Text("· \(Shown.bytes(s?.gpu.memoryInUseBytes ?? .unavailable("")).inline)")
                        .font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2).monospacedDigit()
                }
                Sparkline(values: range.slice(range.isRecorded ? recorded.values(.gpuUtilization) : model.history.gpu), color: Tokens.Palette.gpu, slots: range.slots, lineWidth: 1.4, fillOpacity: 0.3)
                    .frame(height: 26 * Look.current.graphScale)
                    .accessibilityLabel("GPU use over \(range.spokenSpan)")
            }
        }
        .padding(.vertical, 10).padding(.horizontal, 12)
        .card(radius: 12)
    }
}

/// A label whose icon takes a resource colour.
struct TintedIconLabel: LabelStyle {
    var color: Color
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 7) {
            configuration.icon.foregroundStyle(color).font(.system(size: 12, weight: .semibold))
            configuration.title
        }
    }
}

/// One bar per core, performance cores in the CPU colour and efficiency cores in the
/// memory colour, as the design draws them. Performance cores first.
struct CoreBars: View {
    var cores: [CoreUsage]
    var height: CGFloat

    var body: some View {
        let ordered = cores.filter { $0.kind == .performance } + cores.filter { $0.kind == .efficiency }
        HStack(alignment: .bottom, spacing: 4) {
            ForEach(ordered) { core in
                let value = core.usage.value
                GeometryReader { proxy in
                    ZStack(alignment: .bottom) {
                        RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Tokens.Palette.card2)
                        if let value {
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(core.kind == .performance ? Tokens.Palette.cpu : Tokens.Palette.memory)
                                .frame(height: max(2, proxy.size.height * value))
                        }
                    }
                }
                .help("\(core.kind == .performance ? "Performance" : "Efficiency") core \(core.label(among: cores)): \(Shown.percent(core.usage).inline)")
                .accessibilityElement()
                .accessibilityLabel("\(core.kind == .performance ? "Performance" : "Efficiency") core \(core.label(among: cores))")
                .accessibilityValue(Shown.percent(core.usage).spoken())
            }
        }
        .frame(height: height)
    }
}
