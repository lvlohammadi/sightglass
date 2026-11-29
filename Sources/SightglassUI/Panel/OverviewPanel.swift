import SightglassEngine
import SwiftUI

/// The combined item's panel: `design/Main.dc.html`.
struct OverviewPanel: View {
    var model: AppModel
    var coordinator: PanelCoordinator
    @State private var listMode: OwnerListMode = .apps
    @State private var expanded: Set<OwnerID> = []

    var body: some View {
        let s = model.snapshot
        VStack(alignment: .leading, spacing: Look.current.sectionGap) {
            header
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                VitalCard(module: .cpu, title: String(localized: "CPU"), note: s.map { "\($0.machine.performanceCores)P + \($0.machine.efficiencyCores)E" } ?? "",
                          shown: .percent(s?.cpu.total ?? .unavailable("Starting")), level: s?.cpu.total.value,
                          sub: s?.cpu.loadAverage.first.map { String(format: "load %.2f", $0) },
                          values: model.history.cpuTotal, color: Tokens.Palette.cpu, coordinator: coordinator)
                VitalCard(module: .memory, title: String(localized: "Memory"), chip: pressureChip(s?.memory.pressure),
                          shown: .percent(s?.memory.usedFraction ?? .unavailable("Starting")), level: s?.memory.usedFraction.value,
                          sub: s.flatMap { snap in snap.memory.usedBytes.value.map { "\(Format.bytes($0).text) of \(Format.bytes(snap.memory.totalBytes).text)" } },
                          values: model.history.memoryUsedFraction, color: Tokens.Palette.memory, coordinator: coordinator)
                VitalCard(module: .cpu, title: String(localized: "GPU"), note: s.flatMap { $0.gpu.memoryInUseBytes.value.map { Format.bytes($0).text } } ?? "",
                          shown: .percent(s?.gpu.utilization ?? .unavailable("Starting")), level: s?.gpu.utilization.value, sub: nil,
                          values: model.history.gpu, color: Tokens.Palette.gpu, coordinator: coordinator)
                VitalCard(module: .network, title: String(localized: "Network"), note: s?.network.primaryDisplayName ?? "",
                          shown: .rate(s?.network.downBytesPerSecond ?? .unavailable("Starting")),
                          level: s?.network.downBytesPerSecond.value.map(StatusContentBuilder.rateLevel),
                          sub: s.map { "↑ \(Shown.rate($0.network.upBytesPerSecond).inline)" },
                          values: model.history.networkDown, ceiling: nil, color: Tokens.Palette.network, prefix: "↓ ", coordinator: coordinator)
            }
            secondary(s)
            Hairline()
            owners
            footer(s)
        }
        .padding(Look.current.panelPadding)
        .frame(width: coordinator.panelWidth(.overview), alignment: .topLeading)
    }

    private var header: some View {
        let status = model.statusLine
        return HStack(spacing: 9) {
            GlyphView(health: model.health, size: 18,
                      level: Double(GlyphLevel.step(GlyphLevel.pressure(cpu: model.snapshot?.cpu.total.value, memory: model.snapshot?.memory.pressure.value,
                                                                         thermal: model.snapshot?.thermal.pressure.value))) / Double(GlyphLevel.steps),
                      wave: GlyphLevel.wave(cpu: model.snapshot?.cpu.total.value))
                .frame(width: 26, height: 26)
                .background(Tokens.Palette.card2, in: RoundedRectangle(cornerRadius: Tokens.Radius.sm, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Tokens.Radius.sm, style: .continuous).strokeBorder(Tokens.Palette.line, lineWidth: 1))
            VStack(alignment: .leading, spacing: 1) {
                Text("This Mac").font(Tokens.Typography.h3)
                HStack(spacing: 5) {
                    if status.tone == .warn || status.tone == .crit { PulseDot(color: status.tone == .crit ? Tokens.Palette.crit : Tokens.Palette.warn) }
                    Text(status.text)
                }
                .font(Tokens.Typography.small)
                .foregroundStyle(status.tone == .warn ? Tokens.Palette.warn : status.tone == .crit ? Tokens.Palette.crit : Tokens.Palette.text2)
            }
            .accessibilityElement(children: .combine)
            Spacer()
            IconButton(symbol: "macwindow", label: String(localized: "Open the main window")) { coordinator.openInWindow(.overview) }
            IconButton(symbol: "gearshape", label: String(localized: "Settings")) {
                coordinator.closeAll()
                coordinator.actions?.openSettings()
            }
        }
    }

    private func pressureChip(_ p: Reading<MemoryPressure>?) -> Chip? {
        switch p?.value {
        case .normal: Chip(text: String(localized: "Normal"), style: .ok, height: 17)
        case .warning: Chip(text: String(localized: "Pressure"), style: .warn, height: 17)
        case .critical: Chip(text: String(localized: "Critical"), style: .crit, height: 17)
        case nil: nil
        }
    }

    private func secondary(_ s: Snapshot?) -> some View {
        HStack {
            item("thermometer.medium", Shown.celsius(s?.thermal.cpuTemperatureCelsius ?? .unavailable("")).inline, "CPU temperature")
            Spacer()
            item("bolt", Shown.watts(s?.battery.systemPowerWatts ?? .unavailable("")).inline, "System power")
            Spacer()
            if let b = s?.battery, b.isPresent {
                item(b.isCharging.value == true ? "battery.100percent.bolt" : "battery.100percent", level: b.chargeFraction.value,
                     Shown.percent(b.chargeFraction).inline + (b.timeRemainingSeconds.value.map { " · " + (b.timeRemainingSeconds.isEstimated ? "≈" : "") + Format.duration(seconds: $0) } ?? ""), "Battery")
                Spacer()
            }
            item("internaldrive", s?.disk.bootVolume.map { "\(Format.diskBytes($0.availableBytes).text) free" } ?? "—", "Startup disk")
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

    private var owners: some View {
        VStack(alignment: .leading, spacing: 2) {
            SectionTitle(title: String(localized: "Using your Mac now")) {
                OwnerListSwitch(mode: $listMode)
                Button("All ›") { coordinator.openInWindow(.overview) }
                    .buttonStyle(.plain).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2)
            }
            let rows = Array(model.cpuOwners.prefix(3))
            let measure = ProcessMeasure.cpu(cores: model.snapshot?.machine.coreCount ?? 1, scale: model.settings.cpuScale)
            if listMode == .processes {
                ProcessRows(attribution: model.snapshot?.attribution, measure: measure, color: Tokens.Palette.cpu, limit: 3)
            } else if rows.isEmpty {
                QuietNote(text: String(localized: "Measuring who is using the Mac…"))
            } else {
                let top = max(rows.compactMap(\.cpu.value).max() ?? 1, 0.25)
                ForEach(rows) { o in
                    let cpu = CPUFigures.owner(o.cpu, cores: model.snapshot?.machine.coreCount ?? 1, scale: model.settings.cpuScale)
                    let text = "\(cpu.inline) · \(Format.bytes(o.memoryBytes).text) · \(Shown.watts(o.energyWatts).inline)"
                    ExpandableOwner(id: o.id, expanded: $expanded, attribution: model.snapshot?.attribution, measure: measure, color: Tokens.Palette.cpu) {
                        OwnerRow(owner: o, value: Shown(text: text, state: cpu.state), detail: ownerDetail(o),
                                 fraction: (o.cpu.value ?? 0) / top, color: Tokens.Palette.cpu, trend: .cpu)
                    }
                }
            }
        }
        .processList(active: listMode == .processes || !expanded.isEmpty, model: model)
    }

    private func footer(_ s: Snapshot?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            RewindEntry(model: model)
            HStack {
                SelfCostLine(cost: s?.selfCost)
                Spacer()
                WhyEntry(model: model)
                if model.isPaused { Chip(text: String(localized: "Paused"), style: .plain) }
            }
        }
        .padding(.horizontal, 4)
    }
}

/// One of the four vitals cards in the overview panel (DESIGN.md 16.3): title and note, the
/// value, a small ring at the top right, and the last minute as a graph across the lower half,
/// flush with the card's edges. Opens that module's panel.
struct VitalCard: View {
    var module: Module
    var title: String
    var note: String = ""
    var chip: Chip? = nil
    var shown: Shown
    /// The 0...1 level the ring shows; nil leaves the ring empty.
    var level: Double? = nil
    var sub: String?
    var values: [Double?]
    var ceiling: Double? = 1
    var color: Color
    var prefix: String = ""
    var coordinator: PanelCoordinator

    var body: some View {
        let graphHeight: CGFloat = Look.current.isCompact ? 34 : 44
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .top, spacing: 6) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(title).capStyle().lineLimit(1).fixedSize()
                        if let chip { chip.help("Memory pressure") } else {
                            Text(note).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3).lineLimit(1)
                        }
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        if !prefix.isEmpty { Text(prefix.trimmingCharacters(in: .whitespaces)).font(Tokens.Typography.mid).accessibilityHidden(true) }
                        ValueText(shown: shown, font: prefix.isEmpty ? Tokens.Typography.big : Tokens.Typography.mid,
                                  size: prefix.isEmpty ? 30 : 20, tracking: prefix.isEmpty ? Tokens.Typography.bigTracking : Tokens.Typography.midTracking)
                    }
                    .frame(height: 34, alignment: .bottomLeading)
                }
                Spacer(minLength: 0)
                RingGauge(value: level, color: color, lineWidth: 3.5, estimated: shown.state == .estimated)
                    .frame(width: 24, height: 24)
                    .padding(.top, 1)
            }
            Text(sub ?? " ").font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2).lineLimit(1)
                .monospacedDigit().fontDesign(Look.current.fontDesign)
            // Until a minute has been recorded the graph spans what there is, so a card opened
            // just after launch is not empty on its left.
            let recent = Array(values.suffix(60))
            Sparkline(values: recent, color: color, ceiling: ceiling, slots: min(max(recent.count, 2), 60), fillOpacity: 0.34)
                .frame(height: graphHeight)
                .padding(.horizontal, -12)
                .padding(.top, 4)
        }
        .padding(.top, 10)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(radius: 12)
        .contentShape(Rectangle())
        .onTapGesture { coordinator.replace(.overview, with: module) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title): \(shown.spoken())" + (sub.map { ", \($0)" } ?? ""))
        .accessibilityAddTraits(.isButton)
    }
}
