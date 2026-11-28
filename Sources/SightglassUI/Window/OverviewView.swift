import SightglassEngine
import SwiftUI

/// The window's Overview: `design/Overview.dc.html`.
struct OverviewView: View {
    var model: AppModel
    @Bindable var state: WindowState
    @State private var slice: Slice = .owner

    enum Slice: Hashable { case owner, worktree }

    var body: some View {
        let s = model.snapshot
        VStack(alignment: .leading, spacing: 18) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 165), spacing: 12)], spacing: 12) {
                card("CPU", s?.cpu.loadAverage.first.map { String(format: "load %.2f", $0) } ?? "", .percent(s?.cpu.total ?? .unavailable("")), nil,
                     model.history.cpuTotal, 1, Tokens.Palette.cpu, .cpu)
                card("GPU", s?.gpu.memoryInUseBytes.value.map { Format.bytes($0).text } ?? "", .percent(s?.gpu.utilization ?? .unavailable("")), nil,
                     model.history.gpu, 1, Tokens.Palette.gpu, .cpu)
                card("Memory", "pressure \(s?.memory.pressure.value?.rawValue ?? "—")", .percent(s?.memory.usedFraction ?? .unavailable("")),
                     s?.memory.usedBytes.value.map { "\(Format.bytes($0).text) of \(Format.bytes(s!.memory.totalBytes).text)" },
                     model.history.memoryUsedFraction, 1, Tokens.Palette.memory, .memory)
                card("Disk", s?.disk.bootVolume.map { "\(Format.diskBytes($0.availableBytes).text) free" } ?? "", .rate(s?.disk.writeBytesPerSecond ?? .unavailable("")), "write",
                     model.history.diskWrite, nil, Tokens.Palette.disk, .disk)
                card("Network", s?.network.primaryDisplayName ?? "", .rate(s?.network.downBytesPerSecond ?? .unavailable("")), "down",
                     model.history.networkDown, nil, Tokens.Palette.network, .network)
                card("Power", Shown.celsius(s?.thermal.cpuTemperatureCelsius ?? .unavailable("")).inline, .watts(s?.battery.systemPowerWatts ?? .unavailable("")), "system",
                     model.history.systemPowerWatts, nil, Tokens.Palette.power, .power)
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
                VStack(alignment: .leading, spacing: 2) {
                    Text("Using your Mac now").font(Tokens.Typography.h3)
                    Text("One owner per process, so the rows add up to the total").font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2)
                }
                Spacer()
                Segmented(options: [(Slice.owner, "By owner", true), (Slice.worktree, "By worktree", true)], selection: $slice, label: "Slice")
            }
            .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 6)
            if slice == .owner {
                OwnersTable(owners: Array(model.cpuOwners.prefix(10)), columns: [.cpu, .memory, .energy, .disk, .network],
                            cores: s?.machine.coreCount ?? 1, scale: model.settings.cpuScale)
            } else {
                WorktreeTable(worktrees: s?.attribution?.worktrees ?? [])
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
        guard let a else { return "Waiting for two process samples." }
        let share = a.attributedCPUFraction.value.map { "\(Format.percent($0))% of CPU activity is attributed. " } ?? ""
        return share + "\(a.unreadableProcessCount) of \(a.totalProcessCount) processes belong to macOS or other users and show totals only without the helper."
    }

    private func cores(_ s: Snapshot?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Cores").font(Tokens.Typography.h3)
                Spacer()
                Text("\(s?.machine.performanceCores ?? 0) performance · \(s?.machine.efficiencyCores ?? 0) efficiency")
                    .font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3)
            }
            CoreBars(cores: s?.cpu.cores ?? [], height: 64)
            HStack {
                legend("Performance \(Shown.percent(s?.cpu.performanceAverage ?? .unavailable("")).inline)", Tokens.Palette.cpu)
                Spacer()
                legend("Efficiency \(Shown.percent(s?.cpu.efficiencyAverage ?? .unavailable("")).inline)", Tokens.Palette.memory)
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

/// A table of owners with the columns a view asks for.
struct OwnersTable: View {
    enum Column: Hashable { case cpu, memory, energy, disk, network, threads, cpuTime, wakeups }
    var owners: [OwnerUsage]
    var columns: [Column]
    var barColor: Color = Tokens.Palette.cpu
    var cores: Int = 1
    var scale: CPUScale = .oneCore

    var body: some View {
        let top = max(owners.compactMap(\.cpu.value).max() ?? 1, 0.25)
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 0) {
            GridRow {
                header("Owner")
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
                            Text(o.kindDescription).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3).lineLimit(1)
                        }
                    }
                    ForEach(columns, id: \.self) { cell($0, o, top: top) }
                }
                .padding(.vertical, 7)
                .accessibilityElement(children: .combine)
                Divider().gridCellUnsizedAxes(.horizontal)
            }
        }
        .padding(.horizontal, 16)
        .font(.system(size: 13))
        .monospacedDigit()
    }

    private func header(_ text: String, right: Bool = false) -> some View {
        Text(text).font(.system(size: 11, weight: .semibold)).foregroundStyle(Tokens.Palette.text3)
            .gridColumnAlignment(right ? .trailing : .leading)
    }

    private func title(_ c: Column) -> String {
        switch c {
        case .cpu: "CPU"
        case .memory: "Memory"
        case .energy: "Energy"
        case .disk: "Disk"
        case .network: "Network"
        case .threads: "Threads"
        case .cpuTime: "CPU time"
        case .wakeups: "Wakeups / s"
        }
    }

    @ViewBuilder private func cell(_ c: Column, _ o: OwnerUsage, top: Double) -> some View {
        switch c {
        case .cpu:
            HStack(spacing: 8) {
                InlineValue(shown: CPUFigures.owner(o.cpu, cores: cores, scale: scale))
                    .frame(width: 48, alignment: .trailing)
                UsageBar(fraction: (o.cpu.value ?? 0) / top, color: barColor).frame(minWidth: 80)
            }
        case .memory: Text(Format.bytes(o.memoryBytes).text)
        case .energy: InlineValue(shown: .watts(o.energyWatts))
        case .disk:
            InlineValue(shown: .rate(o.diskReadBytesPerSecond.combined(with: o.diskWriteBytesPerSecond, +)), color: Tokens.Palette.text2)
        case .network: InlineValue(shown: .rate(o.networkBytesPerSecond), color: Tokens.Palette.text2)
        case .threads: Text(Format.grouped(o.threadCount)).foregroundStyle(Tokens.Palette.text2)
        case .cpuTime: Text(Format.duration(seconds: o.cpuTimeSeconds)).foregroundStyle(Tokens.Palette.text2)
        case .wakeups: InlineValue(shown: Shown.from(o.wakeupsPerSecond) { Format.grouped(Int($0.rounded())) }, color: Tokens.Palette.text2)
        }
    }
}

struct WorktreeTable: View {
    var worktrees: [WorktreeUsage]

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 0) {
            GridRow {
                Text("Worktree"); Text("Running").gridColumnAlignment(.leading)
                Text("CPU").gridColumnAlignment(.trailing); Text("Memory").gridColumnAlignment(.trailing)
            }
            .font(.system(size: 11, weight: .semibold)).foregroundStyle(Tokens.Palette.text3)
            .padding(.vertical, 8)
            Divider().gridCellUnsizedAxes(.horizontal)
            if worktrees.isEmpty {
                GridRow { Text("Waiting for two process samples.").foregroundStyle(Tokens.Palette.text3).gridCellColumns(4) }.padding(.vertical, 8)
            }
            ForEach(worktrees) { w in
                GridRow {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(w.title).font(Tokens.Typography.h3).foregroundStyle(w.path == nil ? Tokens.Palette.text2 : Tokens.Palette.text1)
                        if let path = w.path {
                            Text(path.replacingOccurrences(of: NSHomeDirectory(), with: "~")).font(Tokens.Typography.spec).foregroundStyle(Tokens.Palette.text3).lineLimit(1)
                        }
                    }
                    Text(w.path == nil ? "\(w.processCount) processes" : w.ownerNames.prefix(3).joined(separator: ", "))
                        .font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2).lineLimit(1)
                    InlineValue(shown: Shown.from(w.cpu, unit: "%") { String(format: "%.1f", $0 * 100) })
                    Text(Format.bytes(w.memoryBytes).text)
                }
                .padding(.vertical, 7)
                .accessibilityElement(children: .combine)
                Divider().gridCellUnsizedAxes(.horizontal)
            }
        }
        .padding(.horizontal, 16)
        .font(.system(size: 13))
        .monospacedDigit()
    }
}
