import SightglassEngine
import SightglassNetwork
import SwiftUI

/// The window's Overview: `design/Overview.dc.html`.
struct OverviewView: View {
    var model: AppModel
    @Bindable var state: WindowState
    @State private var slice: Slice = .owner

    enum Slice: Hashable { case owner, worktree }

    var body: some View {
        let s = model.snapshot
        let load = s?.cpu.loadAverage.first.map { String(format: "%.2f", $0) }
        let pressure = s?.memory.pressure.value?.rawValue ?? "—"
        VStack(alignment: .leading, spacing: 18) {
            // Three columns: the six cards make two full rows instead of four and two.
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 165), spacing: 12), count: 3), spacing: 12) {
                card(String(localized: "CPU"), load.map { String(localized: "load \($0)") } ?? "", .percent(s?.cpu.total ?? .unavailable("")), nil,
                     model.history.cpuTotal, 1, Tokens.Palette.cpu, .cpu)
                card(String(localized: "GPU"), s?.gpu.memoryInUseBytes.value.map { Format.bytes($0).text } ?? "", .percent(s?.gpu.utilization ?? .unavailable("")), nil,
                     model.history.gpu, 1, Tokens.Palette.gpu, .cpu)
                card(String(localized: "Memory"), String(localized: "pressure \(pressure)"), .percent(s?.memory.usedFraction ?? .unavailable("")),
                     s?.memory.usedBytes.value.map { String(localized: "\(Format.bytes($0).text) of \(Format.bytes(s!.memory.totalBytes).text)") },
                     model.history.memoryUsedFraction, 1, Tokens.Palette.memory, .memory)
                card(String(localized: "Disk"), s?.disk.bootVolume.map { String(localized: "\(Format.diskBytes($0.shownFreeBytes).text) free") } ?? "", .rate(s?.disk.writeBytesPerSecond ?? .unavailable("")), String(localized: "write"),
                     model.history.diskWrite, nil, Tokens.Palette.disk, .disk)
                card(String(localized: "Network"), s?.network.primaryDisplayName ?? "", .rate(s?.network.downBytesPerSecond ?? .unavailable("")), String(localized: "down"),
                     model.history.networkDown, nil, Tokens.Palette.network, .network)
                card(String(localized: "Power"), Shown.celsius(s?.thermal.cpuTemperatureCelsius ?? .unavailable("")).inline, .watts(s?.battery.systemPowerWatts ?? .unavailable("")), String(localized: "system"),
                     model.history.systemPowerWatts, nil, Tokens.Palette.power, .power)
            }
            if let note = ResolutionNote.text(model.history, feed: .cpu, points: 120, mode: model.settings.performanceMode) {
                HStack(spacing: 8) {
                    Image(systemName: "clock.arrow.circlepath").font(.system(size: 12))
                    Text(note)
                    if model.settings.performanceMode != .detailed {
                        Button("Keep every second") { model.settings.performanceMode = .detailed }
                            .buttonStyle(.link)
                    }
                }
                .font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2)
            }
            HStack(alignment: .top, spacing: 16) {
                owners(s).frame(minWidth: 520).layoutPriority(1)
                VStack(spacing: 16) {
                    cores(s)
                }
                .frame(width: 300)
            }
        }
    }

    private func card(_ title: String, _ note: String, _ shown: Shown, _ sub: String?, _ values: [Double?], _ ceiling: Double?,
                      _ color: Color, _ area: WindowArea) -> some View {
        Button { state.area = area } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(title).capStyle()
                    Spacer()
                    Text(note).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3).lineLimit(1)
                }
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    ValueText(shown: shown)
                    if let sub { Text(sub).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2) }
                }
                Sparkline(values: Array(values.suffix(120)), color: color, ceiling: ceiling, slots: 120, fillOpacity: 0.15)
                    .frame(height: 44)
                    .padding(.horizontal, -14)
                    .padding(.top, 6)
            }
            .padding(.top, 12).padding(.horizontal, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .card()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .lift()
        .accessibilityLabel("\(title): \(shown.spoken())")
    }

    private func owners(_ s: Snapshot?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Using your Mac now").font(Tokens.Typography.h3)
                Spacer()
                Segmented(options: [(Slice.owner, String(localized: "By owner"), true), (Slice.worktree, String(localized: "By worktree"), true)], selection: $slice, label: String(localized: "Slice"))
            }
            .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 6)
            if slice == .owner {
                OwnersTable(owners: Array(model.cpuOwners.prefix(10)), columns: [.cpu, .memory, .energy, .disk, .network],
                            cores: s?.machine.coreCount ?? 1, scale: model.settings.cpuScale,
                            remainder: s?.attribution?.remainder, networkRates: OwnersTable.networkRates(model.network.value))
                    .equatable()
                    .readsOwnerNetwork()
            } else {
                WorktreeTable(worktrees: s?.attribution?.worktrees ?? []).equatable()
            }
            Hairline()
            HStack(spacing: 6) {
                Image(systemName: "info.circle").font(.system(size: 12))
                Text(coverageText(s?.attribution))
            }
            .font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2)
            .padding(.horizontal, 16).padding(.vertical, 10)
        }
        .card()
    }

    private func coverageText(_ a: Attribution?) -> String {
        guard let a else { return String(localized: "Waiting for two process samples") }
        let busy = a.busyCores.value.map { String(localized: "\(Format.fixed($0, decimals: 1)) cores busy") + " · " } ?? ""
        return busy + String(localized: "\(a.unreadableProcessCount) of \(a.totalProcessCount) processes not readable")
    }

    private func cores(_ s: Snapshot?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Cores").font(Tokens.Typography.h3)
                Spacer()
                // The machine is known before the first sample: never "0 performance · 0 efficiency".
                Text("\(s?.machine.performanceCores ?? model.machine.performanceCores) performance · \(s?.machine.efficiencyCores ?? model.machine.efficiencyCores) efficiency")
                    .font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3)
            }
            CoreBars(cores: s?.cpu.cores ?? [], height: 64)
            HStack {
                legend(String(localized: "Performance \(Shown.percent(s?.cpu.performanceAverage ?? .unavailable("")).inline)"), Tokens.Palette.cpu)
                Spacer()
                legend(String(localized: "Efficiency \(Shown.percent(s?.cpu.efficiencyAverage ?? .unavailable("")).inline)"), Tokens.Palette.memory)
            }
        }
        .padding(.vertical, 14).padding(.horizontal, 16)
        .card()
    }

    private func legend(_ text: String, _ color: Color) -> some View {
        HStack(spacing: 5) { Circle().fill(color).frame(width: 7, height: 7); Text(text) }
            .font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2)
    }
}

/// A table of owners with the columns a view asks for. Equatable, so the window's once-a-second
/// update skips it while the rows are the same (they change with the process sweep, every 2 s).
struct OwnersTable: View, Equatable {
    enum Column: Hashable { case cpu, memory, energy, disk, network, threads, cpuTime, wakeups }
    var owners: [OwnerUsage]
    var columns: [Column]
    var barColor: Color = Tokens.Palette.cpu
    var cores: Int = 1
    var scale: CPUScale = .oneCore
    /// What no row accounts for, shown last so the CPU column adds up to the busy cores.
    var remainder: Remainder? = nil
    /// Per-app traffic from the network monitor (down plus up, bytes per second), by owner key and
    /// by name, for owners whose own reading has no network figure.
    var networkRates: [String: Double] = [:]

    static func networkRates(_ sample: NetworkSample?) -> [String: Double] {
        var out: [String: Double] = [:]
        for app in sample?.apps.value ?? [] {
            guard let rate = app.rate else { continue }
            let total = rate.rxBytesPerSecond + rate.txBytesPerSecond
            out[app.app.key, default: 0] += total
            out["name:" + app.app.name, default: 0] += total
        }
        return out
    }

    private func network(_ o: OwnerUsage) -> Reading<Double> {
        if o.networkBytesPerSecond.isAvailable { return o.networkBytesPerSecond }
        if let rate = networkRates[o.owner.id.key] ?? networkRates["name:" + o.owner.name] { return .measured(rate) }
        return o.networkBytesPerSecond
    }

    /// Equal when everything the table shows is the same: names, kinds, each cell's text as
    /// formatted and each bar to the pixel. Raw readings change every second even when the
    /// displayed figures do not, and re-laying out the whole grid (with its ViewThatFits per
    /// row) was most of the window's per-second cost.
    nonisolated static func == (a: OwnersTable, b: OwnersTable) -> Bool { a.shownKey == b.shownKey }

    /// What the table shows, computed once when the table is made.
    private(set) var shownKey: [String] = []

    init(owners: [OwnerUsage], columns: [Column], barColor: Color = Tokens.Palette.cpu, cores: Int = 1, scale: CPUScale = .oneCore,
         remainder: Remainder? = nil, networkRates: [String: Double] = [:]) {
        self.owners = owners; self.columns = columns; self.barColor = barColor; self.cores = cores; self.scale = scale
        self.remainder = remainder; self.networkRates = networkRates
        shownKey = makeShownKey()
    }

    private func makeShownKey() -> [String] {
        let top = max(owners.compactMap(\.cpu.value).max() ?? 1, 0.25)
        var key = ["\(columns)", "\(cores)", "\(scale)", "\(barColor)"]
        for o in owners {
            key.append(o.owner.id.key + "|" + o.owner.name + "|" + o.kindDescription)
            key.append(columns.map { cellText($0, o) }.joined(separator: "|") + "|" + String(Int(((o.cpu.value ?? 0) / top * 56).rounded())))
        }
        if let r = remainder {
            key.append("remainder|" + CPUFigures.owner(r.cpu, cores: cores, scale: scale).inline + "|" + Shown.bytes(r.memoryBytes).inline
                       + "|" + Shown.watts(r.energyWatts).inline + "|" + String(Int(((r.cpu.value ?? 0) / top * 56).rounded())))
        }
        return key
    }

    /// The text a cell shows, for comparing tables (the same formatting as `cell`).
    func cellText(_ c: Column, _ o: OwnerUsage) -> String {
        switch c {
        case .cpu: CPUFigures.owner(o.cpu, cores: cores, scale: scale).inline
        case .memory: Format.bytes(o.memoryBytes).panel.text
        case .energy: Shown.watts(o.energyWatts).inline
        case .disk: Shown.rate(o.diskReadBytesPerSecond.combined(with: o.diskWriteBytesPerSecond, +)).inline
        case .network: Shown.rate(network(o)).inline
        case .threads: Format.grouped(o.threadCount)
        case .cpuTime: Format.duration(seconds: o.cpuTimeSeconds)
        case .wakeups: Shown.from(o.wakeupsPerSecond) { Format.grouped(Int($0.rounded())) }.inline
        }
    }

    var body: some View {
        let top = max(owners.compactMap(\.cpu.value).max() ?? 1, 0.25)
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 0) {
            GridRow {
                header(String(localized: "Owner"))
                ForEach(columns, id: \.self) { header(title($0), right: $0 != .cpu) }
            }
            .padding(.vertical, 8)
            Divider().gridCellUnsizedAxes(.horizontal)
            ForEach(owners) { o in
                GridRow {
                    HStack(spacing: 9) {
                        OwnerIcon(owner: o.owner)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(o.owner.name).font(Tokens.Typography.h3).lineLimit(1)
                            // Whole, or the kind alone: "App · 6 proce…" says less than "App".
                            ViewThatFits(in: .horizontal) {
                                Text(o.kindDescription).lineLimit(1)
                                Text(o.kindDescription.components(separatedBy: " · ").first ?? o.kindDescription).lineLimit(1)
                                Text(o.kindDescription.components(separatedBy: " ").first ?? o.kindDescription).lineLimit(1)
                            }
                            .font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3)
                        }
                    }
                    // The owner column takes the room the figures do not need.
                    .frame(minWidth: 120, maxWidth: .infinity, alignment: .leading)
                    .layoutPriority(1)
                    ForEach(columns, id: \.self) { cell($0, o, top: top) }
                }
                .padding(.vertical, 7)
                .accessibilityElement(children: .combine)
                Divider().gridCellUnsizedAxes(.horizontal)
            }
            if let r = remainder {
                GridRow {
                    HStack(spacing: 9) {
                        SymbolTile(symbol: "lock.shield")
                        Text("System (not readable)").font(Tokens.Typography.h3).foregroundStyle(Tokens.Palette.text2).lineLimit(1)
                    }
                    ForEach(columns, id: \.self) { remainderCell($0, r, top: top) }
                }
                .padding(.vertical, 7)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.horizontal, 16)
        .font(Tokens.Typography.body)
        .monospacedDigit()
    }

    @ViewBuilder private func remainderCell(_ c: Column, _ r: Remainder, top: Double) -> some View {
        switch c {
        case .cpu:
            HStack(spacing: 8) {
                InlineValue(shown: CPUFigures.owner(r.cpu, cores: cores, scale: scale)).frame(width: 48, alignment: .trailing)
                UsageBar(fraction: (r.cpu.value ?? 0) / top, color: barColor.opacity(0.45)).frame(width: 56)
            }
        case .memory: InlineValue(shown: .bytes(r.memoryBytes), color: Tokens.Palette.text2)
        case .energy: InlineValue(shown: .watts(r.energyWatts), color: Tokens.Palette.text2)
        default: Text("—").foregroundStyle(Tokens.Palette.text3)
        }
    }

    private func header(_ text: String, right: Bool = false) -> some View {
        Text(text).font(Tokens.Typography.caption).foregroundStyle(Tokens.Palette.text3)
            .gridColumnAlignment(right ? .trailing : .leading)
    }

    private func title(_ c: Column) -> String {
        switch c {
        case .cpu: String(localized: "CPU")
        case .memory: String(localized: "Memory")
        case .energy: String(localized: "Energy")
        case .disk: String(localized: "Disk")
        case .network: String(localized: "Network")
        case .threads: String(localized: "Threads")
        case .cpuTime: String(localized: "CPU time")
        case .wakeups: String(localized: "Wakeups / s")
        }
    }

    @ViewBuilder private func cell(_ c: Column, _ o: OwnerUsage, top: Double) -> some View {
        switch c {
        case .cpu:
            HStack(spacing: 8) {
                InlineValue(shown: CPUFigures.owner(o.cpu, cores: cores, scale: scale))
                    .frame(width: 48, alignment: .trailing)
                UsageBar(fraction: (o.cpu.value ?? 0) / top, color: barColor).frame(width: 56)
            }
        case .memory: Text(Format.bytes(o.memoryBytes).panel.text)
        case .energy: InlineValue(shown: .watts(o.energyWatts))
        case .disk:
            InlineValue(shown: .rate(o.diskReadBytesPerSecond.combined(with: o.diskWriteBytesPerSecond, +)), color: Tokens.Palette.text2)
        case .network: InlineValue(shown: .rate(network(o)), color: Tokens.Palette.text2)
        case .threads: Text(Format.grouped(o.threadCount)).foregroundStyle(Tokens.Palette.text2)
        case .cpuTime: Text(Format.duration(seconds: o.cpuTimeSeconds)).foregroundStyle(Tokens.Palette.text2)
        case .wakeups: InlineValue(shown: Shown.from(o.wakeupsPerSecond) { Format.grouped(Int($0.rounded())) }, color: Tokens.Palette.text2)
        }
    }
}

struct WorktreeTable: View, Equatable {
    var worktrees: [WorktreeUsage]

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 0) {
            GridRow {
                Text("Worktree"); Text("Running").gridColumnAlignment(.leading)
                Text("CPU").gridColumnAlignment(.trailing); Text("Memory").gridColumnAlignment(.trailing)
            }
            .font(Tokens.Typography.caption).foregroundStyle(Tokens.Palette.text3)
            .padding(.vertical, 8)
            Divider().gridCellUnsizedAxes(.horizontal)
            if worktrees.isEmpty {
                GridRow { Text("Waiting for two process samples.").foregroundStyle(Tokens.Palette.text3).gridCellColumns(4) }.padding(.vertical, 8)
            }
            ForEach(worktrees) { w in
                GridRow {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(w.title).font(Tokens.Typography.h3).foregroundStyle(w.path == nil ? Tokens.Palette.text2 : Tokens.Palette.text1).lineLimit(1)
                        if let path = w.path {
                            Text(path.replacingOccurrences(of: NSHomeDirectory(), with: "~")).font(Tokens.Typography.spec).foregroundStyle(Tokens.Palette.text3).lineLimit(1)
                        }
                    }
                    Text(w.path == nil ? String(localized: "\(w.processCount) processes") : w.ownerNames.prefix(3).joined(separator: ", "))
                        .font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2).lineLimit(1)
                    InlineValue(shown: Shown.from(w.cpu, unit: "%") { Format.cpuPercent($0) })
                    Text(Format.bytes(w.memoryBytes).panel.text)
                }
                .padding(.vertical, 7)
                .accessibilityElement(children: .combine)
                Divider().gridCellUnsizedAxes(.horizontal)
            }
        }
        .padding(.horizontal, 16)
        .font(Tokens.Typography.body)
        .monospacedDigit()
    }
}
