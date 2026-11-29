import SightglassEngine
import SwiftUI

/// Memory: `design/PanelMemory.dc.html`.
struct MemoryPanel: View {
    var model: AppModel
    var coordinator: PanelCoordinator
    @State private var range: GraphRange = .live

    var body: some View {
        let s = model.snapshot
        let m = s?.memory
        PanelFrame(module: .memory, subtitle: m.map { "\(Format.bytes($0.totalBytes).text) unified memory" } ?? "", coordinator: coordinator) {
            headline(m)
            composition(m)
            VStack(alignment: .leading, spacing: 6) {
                SectionTitle(title: range == .live ? "Last two minutes" : "Last hour") {
                    HStack(spacing: 10) {
                        legend("In use", Tokens.Palette.memory)
                        legend("Swap", Tokens.Palette.warn)
                    }
                }
                ZStack {
                    PanelGraph(values: model.history.memoryUsedFraction, color: Tokens.Palette.memory, range: range,
                               label: "Memory in use over \(range.spokenSpan)")
                    Sparkline(values: range.slice(swapFractions(m)), color: Tokens.Palette.warn, slots: range.slots, lineWidth: 1.2, fillOpacity: 0)
                        .frame(height: 64)
                }
            }
            KeyValueCard {
                KeyValueRow(key: "Swap used", value: swapText(m))
                KeyValueRow(key: "Compression", value: compressionText(m))
                KeyValueRow(key: "Page-ins · page-outs", value: pagingText(m), note: "per second")
            }
            owners
        } footer: {
            HStack {
                RangeControl(range: $range)
                Spacer()
                SelfCostLine(cost: s?.selfCost)
            }
        }
    }

    private func legend(_ title: String, _ color: Color) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(title)
        }
        .font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2)
    }

    private func headline(_ m: MemoryVitals?) -> some View {
        HStack(alignment: .firstTextBaseline) {
            if let used = m?.usedBytes.value, let total = m?.totalBytes {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(Format.bytes(used).value).font(Tokens.Typography.big).tracking(Tokens.Typography.bigTracking)
                        .foregroundStyle(Tokens.Palette.memory).monospacedDigit().contentTransition(.opacity)
                    Text("of \(Format.bytes(total).text)").font(.system(size: 17, weight: .semibold)).foregroundStyle(Tokens.Palette.text2)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(Format.bytes(used).text) of \(Format.bytes(total).text) used")
            } else {
                ValueText(shown: .dash(m?.usedBytes.reason ?? "Starting"))
            }
            Spacer()
            pressureChip(m?.pressure)
        }
        .padding(.horizontal, 4)
    }

    private func pressureChip(_ p: Reading<MemoryPressure>?) -> some View {
        switch p?.value {
        case .normal: Chip(text: "Pressure normal", style: .ok)
        case .warning: Chip(text: "Pressure: warning", style: .warn)
        case .critical: Chip(text: "Pressure: critical", style: .crit)
        case nil: Chip(text: "Pressure —", style: .plain)
        }
    }

    private func composition(_ m: MemoryVitals?) -> some View {
        let parts: [(String, Reading<UInt64>, Color, Bool)] = [
            ("App", m?.appBytes ?? .unavailable(""), Tokens.Palette.memory, false),
            ("Wired", m?.wiredBytes ?? .unavailable(""), Tokens.Palette.cpu, false),
            ("Compressed", m?.compressedBytes ?? .unavailable(""), Tokens.Palette.gpu, false),
            ("Cached", m?.cachedBytes ?? .unavailable(""), Tokens.Palette.text3, true),
            ("Free", m?.freeBytes ?? .unavailable(""), Tokens.Palette.card2, true),
            ("Other", m?.otherBytes ?? .unavailable(""), Tokens.Palette.line, true),
        ]
        let total = Double(max(m?.totalBytes ?? 1, 1))
        let spoken = parts.map { "\($0.0.lowercased()) \(Shown.bytes($0.1).inline)" }.joined(separator: ", ")
        return VStack(alignment: .leading, spacing: 8) {
            GeometryReader { proxy in
                HStack(spacing: 2) {
                    ForEach(parts.indices, id: \.self) { i in
                        let width = CGFloat(Double(parts[i].1.value ?? 0) / total) * (proxy.size.width - 8)
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(parts[i].2.opacity(parts[i].3 ? 0.45 : 1))
                            .frame(width: max(0, width))
                    }
                }
            }
            .frame(height: 10)
            .accessibilityElement()
            .accessibilityLabel("Memory composition: \(spoken)")
            // A grid that wraps to two rows: a legend is never truncated.
            LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading),
                                GridItem(.flexible(), alignment: .leading)], alignment: .leading, spacing: 5) {
                ForEach(parts.indices, id: \.self) { i in
                    HStack(spacing: 5) {
                        Circle().fill(parts[i].2.opacity(parts[i].3 ? 0.6 : 1)).frame(width: 7, height: 7)
                        Text(parts[i].0).foregroundStyle(Tokens.Palette.text1)
                        Text(Shown.bytes(parts[i].1).inline).foregroundStyle(Tokens.Palette.text2).monospacedDigit()
                    }
                    .fixedSize()
                }
            }
            .font(.system(size: 11))
            .accessibilityHidden(true)
        }
        .padding(.horizontal, 4)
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
            text += growth > 0 ? " · growing \(Format.rate(bytesPerSecond: growth).text)" : " · shrinking"
        }
        return Shown(text: text)
    }

    private func compressionText(_ m: MemoryVitals?) -> Shown {
        guard let m, let ratio = m.compressionRatio.value, let original = m.compressedOriginalBytes.value,
              let packed = m.compressedBytes.value else { return .dash("Compression figures not reported") }
        return Shown(text: String(format: "%.1f×", ratio) + " · \(Format.bytes(original).text) packed into \(Format.bytes(packed).text)")
    }

    private func pagingText(_ m: MemoryVitals?) -> Shown {
        guard let m, let ins = m.pageinsPerSecond.value, let outs = m.pageoutsPerSecond.value else {
            return .dash(m?.pageinsPerSecond.reason ?? "")
        }
        return Shown(text: "\(Format.grouped(Int(ins.rounded()))) · \(Format.grouped(Int(outs.rounded())))")
    }

    private var owners: some View {
        VStack(alignment: .leading, spacing: 2) {
            SectionTitle(title: "Holding memory") {
                Button("All ›") { coordinator.openInWindow(.memory) }
                    .buttonStyle(.plain).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2)
            }
            let rows = Array(model.memoryOwners.prefix(5))
            if rows.isEmpty {
                QuietNote(text: "Measuring who is holding memory…")
            } else {
                let top = Double(max(rows.map(\.memoryBytes).max() ?? 1, 1))
                ForEach(rows) { o in
                    OwnerRow(owner: o, value: .bytes(.measured(o.memoryBytes)), detail: ownerDetail(o),
                             fraction: Double(o.memoryBytes) / top, color: Tokens.Palette.memory,
                             trailingNote: growthNote(o))
                        .help(model.memoryGrowthMinutes > 0 ? "Change over the last \(model.memoryGrowthMinutes) minutes" : "")
                }
                if let s = model.snapshot, let r = s.attribution?.remainder {
                    RemainderRow(value: .bytes(r.memoryBytes), fraction: Double(r.memoryBytes.value ?? 0) / top,
                                 color: Tokens.Palette.memory,
                                 help: "Memory in use that no row above holds: the kernel, wired memory and processes Sightglass cannot read without elevated access.")
                }
            }
        }
    }

    private func growthNote(_ o: OwnerUsage) -> (String, Chip.Style)? {
        guard let delta = model.memoryGrowth[o.id], abs(delta) >= 100 * 1_048_576 else { return nil }
        let text = Format.bytes(UInt64(abs(delta))).text
        return delta > 0 ? ("+\(text)", .warn) : ("−\(text)", .plain)
    }
}
