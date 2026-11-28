import SightglassEngine
import SwiftUI

/// CPU and GPU: `design/PanelCPU.dc.html`.
struct CPUPanel: View {
    var model: AppModel
    var coordinator: PanelCoordinator
    @State private var range: GraphRange = .live

    var body: some View {
        let s = model.snapshot
        let machine = s?.machine
        PanelFrame(module: .cpu, subtitle: machine.map { "\($0.shortChip) · \($0.performanceCores) performance + \($0.efficiencyCores) efficiency" } ?? "",
                   coordinator: coordinator) {
            headline(s)
            PanelGraph(values: model.history.cpuTotal, color: Tokens.Palette.cpu, range: range,
                       label: "CPU use over \(range.spokenSpan), now \(Shown.percent(s?.cpu.total ?? .unavailable("")).spoken())")
            cores(s)
            facts(s)
            owners(s)
            gpu(s)
        } footer: {
            HStack {
                RangeControl(range: $range)
                Spacer()
                SelfCostLine(cost: s?.selfCost)
            }
        }
    }

    private func headline(_ s: Snapshot?) -> some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 0) {
                ValueText(shown: .percent(s?.cpu.total ?? .unavailable("Starting")), font: .system(size: 38, weight: .semibold), size: 38, tracking: -0.9, color: Tokens.Palette.cpu)
                if let s, let busy = CPUFigures.busyCores(s.cpu.total, cores: s.machine.coreCount) {
                    Text(busy).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2).monospacedDigit()
                        .help(CPUFigures.scaleHelp(model.settings.cpuScale, cores: s.machine.coreCount))
                }
            }
            Spacer()
            HStack(spacing: 16) {
                stat("User", s?.cpu.user)
                stat("System", s?.cpu.system)
                stat("Idle", s?.cpu.idle, quiet: true)
            }
        }
        .padding(.horizontal, 4)
    }

    private func stat(_ title: String, _ reading: Reading<Double>?, quiet: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).capStyle()
            InlineValue(shown: .percent(reading ?? .unavailable("")), color: quiet ? Tokens.Palette.text2 : Tokens.Palette.text1)
                .font(Tokens.Typography.h3)
        }
        .accessibilityElement(children: .combine)
    }

    private func cores(_ s: Snapshot?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionTitle(title: "Cores") {
                Text("P \(Shown.percent(s?.cpu.performanceAverage ?? .unavailable("")).inline) · E \(Shown.percent(s?.cpu.efficiencyAverage ?? .unavailable("")).inline)")
                    .font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2)
                    .help("Cluster frequency is not read yet; it needs a costlier counter that runs only while this panel is open.")
            }
            CoreBars(cores: s?.cpu.cores ?? [], height: 54)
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
            SectionTitle(title: "Using the CPU") {
                Button("All ›") { coordinator.openInWindow(.cpu) }
                    .buttonStyle(.plain).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2)
            }
            let rows = Array(model.cpuOwners.prefix(5))
            if rows.isEmpty {
                QuietNote(text: "Measuring who is using the CPU…")
            } else {
                let top = max(rows.compactMap(\.cpu.value).max() ?? 1, 0.25)
                ForEach(rows) { o in
                    OwnerRow(owner: o, value: CPUFigures.owner(o.cpu, cores: s?.machine.coreCount ?? 1, scale: model.settings.cpuScale),
                             detail: ownerDetail(o), fraction: (o.cpu.value ?? 0) / top, color: Tokens.Palette.cpu)
                }
                remainder(s, top: top)
            }
        }
    }

    @ViewBuilder private func remainder(_ s: Snapshot?, top: Double) -> some View {
        if let s, let r = s.attribution?.remainder {
            RemainderRow(value: CPUFigures.owner(r.cpu, cores: s.machine.coreCount, scale: model.settings.cpuScale),
                         fraction: (r.cpu.value ?? 0) / top, color: Tokens.Palette.cpu,
                         help: "CPU used by processes Sightglass cannot read without elevated access (macOS services, the kernel, other users): the measured total minus the rows above.")
        }
    }

    private func gpu(_ s: Snapshot?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("GPU", systemImage: "rectangle.3.group").font(Tokens.Typography.h3).foregroundStyle(Tokens.Palette.text1)
                    .labelStyle(TintedIconLabel(color: Tokens.Palette.gpu))
                    .help("macOS reports GPU use for the whole machine, not per app.")
                Spacer()
                InlineValue(shown: .percent(s?.gpu.utilization ?? .unavailable(""))).font(Tokens.Typography.h3)
                Text("· \(Shown.bytes(s?.gpu.memoryInUseBytes ?? .unavailable("")).inline) in use")
                    .font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2)
            }
            Sparkline(values: range.slice(model.history.gpu), color: Tokens.Palette.gpu, slots: range.slots, lineWidth: 1.4, fillOpacity: 0.18)
                .frame(height: 30)
                .accessibilityLabel("GPU use over \(range.spokenSpan)")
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
