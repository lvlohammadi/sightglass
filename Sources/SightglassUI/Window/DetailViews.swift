import SightglassEngine
import SwiftUI

/// CPU in detail: `design/CPU.dc.html`.
struct CPUDetailView: View {
    var model: AppModel
    @State private var range: GraphRange = .live

    var body: some View {
        let s = model.snapshot
        VStack(alignment: .leading, spacing: 18) {
            VStack(spacing: 0) {
                HStack(alignment: .bottom, spacing: 26) {
                    stat(String(localized: "Total"), .percent(s?.cpu.total ?? .unavailable("")), hero: true)
                    stat(String(localized: "User"), .percent(s?.cpu.user ?? .unavailable("")))
                    stat(String(localized: "System"), .percent(s?.cpu.system ?? .unavailable("")))
                    stat(String(localized: "Idle"), .percent(s?.cpu.idle ?? .unavailable("")))
                    Spacer(minLength: 16)
                    // Short labels in a 2 × 2 grid: at window width a single row broke them mid-word.
                    Grid(alignment: .leading, horizontalSpacing: 26, verticalSpacing: 10) {
                        GridRow {
                            stat(String(localized: "Load"), Self.loadShown(s?.cpu.loadAverage))
                                .help(String(localized: "Load average over 1, 5 and 15 minutes"))
                            stat(String(localized: "Uptime"), s?.uptimeSeconds.map { Shown(text: Format.duration(seconds: $0)) } ?? .dash(String(localized: "Not read yet")))
                        }
                        GridRow {
                            stat(String(localized: "Processes"), s?.attribution.map { Shown(text: "\(Format.grouped($0.totalProcessCount)) · \(Format.grouped($0.threadCount))") } ?? .dash(String(localized: "Waiting for two process samples")))
                                .help(String(localized: "Processes · threads"))
                            stat(String(localized: "Frequency"),
                                 .clusterFrequency(performance: s?.cpu.performanceFrequencyHz ?? .unavailable(String(localized: "Not read yet")),
                                                   efficiency: s?.cpu.efficiencyFrequencyHz ?? .unavailable(String(localized: "Not read yet"))))
                                .help(String(localized: "Performance · efficiency cluster frequency"))
                        }
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 14)
                StackedAreaGraph(total: range.slice(model.history.cpuTotal), lower: range.slice(model.history.cpuSystem),
                                 color: Tokens.Palette.cpu, slots: range.slots)
                    .frame(height: 150)
                    .accessibilityElement()
                    .accessibilityLabel("CPU use over \(range.spokenSpan), user and system stacked")
                HStack {
                    RangeControl(range: $range)
                    Spacer()
                    Text("Sampled every second over the true elapsed time · 100% means all \(s?.machine.coreCount ?? model.machine.coreCount) cores busy")
                        .font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2)
                }
                .padding(.horizontal, 16).padding(.vertical, 10)
            }
            .card()

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Cores").font(Tokens.Typography.h3)
                    Spacer()
                    Text("Performance cluster \(Shown.percent(s?.cpu.performanceAverage ?? .unavailable("")).inline) · Efficiency cluster \(Shown.percent(s?.cpu.efficiencyAverage ?? .unavailable("")).inline)")
                        .font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2)
                }
                // One row per cluster on a shared column count, so no core sits alone on a row.
                let cores = s?.cpu.cores ?? []
                let clusters = [cores.filter { $0.kind == .performance }, cores.filter { $0.kind == .efficiency }].filter { !$0.isEmpty }
                let columns = min(max(clusters.map(\.count).max() ?? 1, 1), 8)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: columns), spacing: 10) {
                    let ordered = clusters.flatMap { cluster in
                        cluster.map { Optional($0) } + Array(repeating: nil, count: (columns - cluster.count % columns) % columns)
                    }
                    ForEach(Array(ordered.enumerated()), id: \.offset) { _, slot in
                      if let core = slot {
                        let color = core.kind == .performance ? Tokens.Palette.cpu : Tokens.Palette.memory
                        VStack(alignment: .leading, spacing: 2) {
                            Text(core.label(among: cores)).capStyle()
                            ValueText.mid(.percent(core.usage))
                            Sparkline(values: Array((core.index < model.history.cores.count ? model.history.cores[core.index] : []).suffix(30)),
                                      color: color, slots: 30, lineWidth: 1.4, fillOpacity: 0.17)
                                .frame(height: 26)
                                .padding(.horizontal, -12)
                        }
                        .padding(.top, 10).padding(.horizontal, 12)
                        .card(radius: 12)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(core.kind == .performance ? "Performance" : "Efficiency") core \(core.label(among: cores)): \(Shown.percent(core.usage).spoken())")
                      } else {
                        Color.clear.frame(height: 1).accessibilityHidden(true)
                      }
                    }
                }
            }

            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Who is using the CPU").font(Tokens.Typography.h3).padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 6)
                    OwnersTable(owners: Array(model.cpuOwners.prefix(12)), columns: [.cpu, .threads, .cpuTime, .wakeups],
                                cores: s?.machine.coreCount ?? 1, scale: model.settings.cpuScale)
                }
                .card()
                .frame(minWidth: 520)
                powerAndHeat(s).frame(width: 300)
            }
        }
        .clusterFrequency(model: model)
    }

    private func stat(_ title: String, _ shown: Shown, hero: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).capStyle().lineLimit(1).fixedSize()
            if hero { ValueText.hero(shown, color: Tokens.Palette.cpu) } else { ValueText.mid(shown).lineLimit(1).fixedSize() }
        }
    }

    private func powerAndHeat(_ s: Snapshot?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Power and heat").font(Tokens.Typography.h3).padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 8)
            row(String(localized: "CPU temperature"), .celsius(s?.thermal.cpuTemperatureCelsius ?? .unavailable("")))
            row(String(localized: "Thermal pressure"), Self.pressureShown(s?.thermal.pressure))
            row(String(localized: "System power"), .watts(s?.battery.systemPowerWatts ?? .unavailable("")))
            row(String(localized: "CPU power"), .dash("This Mac does not report CPU power to apps on macOS 27"))
            row(String(localized: "Fans"), Self.fansShown(s?.thermal.fans))
            Text("CPU power shows a dash because macOS 27 stopped reporting it to apps on this chip. Energy per app still works.")
                .font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3)
                .padding(16)
                .overlay(alignment: .top) { Hairline() }
        }
        .card()
    }

    /// The load averages, "1.20 · 1.05 · 0.98". Before the first sample there are none: a dash
    /// with the reason, never an empty figure.
    static func loadShown(_ load: [Double]?) -> Shown {
        guard let load, !load.isEmpty else { return .dash(String(localized: "Not read yet")) }
        return Shown(text: load.map { String(format: "%.2f", $0) }.joined(separator: " · "))
    }

    /// The thermal state in words, keeping the reading's state: an unread one is a dash with its reason.
    static func pressureShown(_ pressure: Reading<ThermalPressure>?) -> Shown {
        Shown.from(pressure ?? .unavailable(String(localized: "Not read yet"))) { level in
            switch level {
            case .nominal: return String(localized: "Nominal")
            case .fair: return String(localized: "Fair")
            case .serious: return String(localized: "Serious")
            case .critical: return String(localized: "Critical")
            }
        }
    }

    /// Fan speeds, keeping the reading's state: estimated speeds carry ≈ and unread ones their reason.
    static func fansShown(_ fans: Reading<[Fan]>?) -> Shown {
        Shown.from(fans ?? .unavailable(String(localized: "Not read yet"))) { f in
            f.isEmpty ? String(localized: "None") : f.map { Format.grouped(Int($0.rpm.rounded())) }.joined(separator: " · ") + " rpm"
        }
    }

    private func row(_ key: String, _ value: Shown) -> some View {
        HStack {
            Text(key).foregroundStyle(Tokens.Palette.text2)
            Spacer()
            InlineValue(shown: value)
        }
        .padding(.horizontal, 16).padding(.vertical, 9)
        .overlay(alignment: .top) { Hairline() }
    }
}

/// Memory in detail: the panel's composition and figures, with every owner by footprint.
struct MemoryDetailView: View {
    var model: AppModel
    var coordinator: PanelCoordinator

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(spacing: 16) {
                MemoryPanel(model: model, coordinator: coordinator)
                MemoryPressureHour(model: model)
            }
            .frame(width: 420)
            VStack(alignment: .leading, spacing: 0) {
                PanelFindings(model: model, rules: PanelFindings.memory).padding(.horizontal, 16).padding(.top, 14)
                Text("Holding memory").font(Tokens.Typography.h3).padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 6)
                OwnersTable(owners: Array(model.memoryOwners.prefix(14)), columns: [.memory, .cpu, .energy], barColor: Tokens.Palette.memory,
                            cores: model.snapshot?.machine.coreCount ?? 1, scale: model.settings.cpuScale)
                FreeMemoryCard(model: model).padding(16).overlay(alignment: .top) { Hairline() }
            }
            .card()
        }
    }
}

/// The last hour of memory in use with pressure bands behind it (DESIGN 7.4).
private struct MemoryPressureHour: View {
    var model: AppModel
    @State private var bands = PressureBandsModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Pressure, last hour").font(Tokens.Typography.h3)
                Spacer()
                Text("amber warning · red critical").font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3)
            }
            ZStack {
                PressureBandsView(levels: bands.levels)
                Sparkline(values: Array(model.history.memoryUsedFraction.suffix(3_600)), color: Tokens.Palette.memory, ceiling: 1,
                          slots: 3_600, lineWidth: 1.4, showsNewest: false)
            }
            .frame(height: 80)
            .accessibilityElement()
            .accessibilityLabel(String(localized: "Memory used over the last hour, with the stretches under pressure marked"))
        }
        .padding(16)
        .card()
        .task {
            let store = model.historyStore
            store.open()
            let end = Date()
            await bands.load(store.reader, range: DateInterval(start: end.addingTimeInterval(-3_600), end: end), slots: 120)
        }
    }
}
