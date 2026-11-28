import SightglassEngine
import SwiftUI

/// Network: `design/PanelNetwork.dc.html`. The internet-quality probe and per-app
/// traffic belong to later milestones; their places say so instead of showing numbers.
struct NetworkPanel: View {
    var model: AppModel
    var coordinator: PanelCoordinator
    @State private var range: GraphRange = .live

    var body: some View {
        let s = model.snapshot
        let n = s?.network
        PanelFrame(module: .network, subtitle: subtitle(n), coordinator: coordinator) {
            HStack(alignment: .firstTextBaseline, spacing: 18) {
                rate("↓", n?.downBytesPerSecond, color: Tokens.Palette.network)
                rate("↑", n?.upBytesPerSecond, color: nil)
                Spacer()
            }
            .padding(.horizontal, 4)
            MirroredGraph(down: range.slice(model.history.networkDown), up: range.slice(model.history.networkUp), slots: range.slots)
                .frame(height: 72)
                .background(Tokens.Palette.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .accessibilityElement()
                .accessibilityLabel("Download above the line and upload below it, over \(range.spokenSpan)")

            KeyValueCard {
                KeyValueRow(key: "Interface", value: Shown(text: n?.primaryDisplayName.map { "\($0) (\(n?.primaryName ?? ""))" } ?? "No default route"))
                KeyValueRow(key: "Router", value: n?.router.map { Shown(text: $0) } ?? .dash("No router reported"))
                KeyValueRow(key: "DNS", value: (n?.dnsServers.isEmpty ?? true) ? .dash("No DNS servers reported") : Shown(text: n!.dnsServers.prefix(2).joined(separator: " · ")))
                KeyValueRow(key: "VPN", value: Shown(text: (n?.tunnelActive ?? false) ? "Likely active" : "Not detected"), note: "best guess")
            }

            interfaces(n)

            VStack(alignment: .leading, spacing: 4) {
                SectionTitle("Using the network")
                QuietNote(text: "Per-app traffic is not measured yet. It is possible for your own apps through a private system framework and is planned for the Network milestone.")
            }
        } footer: {
            HStack {
                RangeControl(range: $range)
                Spacer()
                SelfCostLine(cost: s?.selfCost)
            }
        }
    }

    private func subtitle(_ n: NetworkVitals?) -> String {
        guard let n else { return "" }
        return n.primaryDisplayName ?? "Offline"
    }

    private func rate(_ arrow: String, _ reading: Reading<Double>?, color: Color?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(arrow).font(Tokens.Typography.big).foregroundStyle(color ?? Tokens.Palette.text1)
            ValueText(shown: .rate(reading ?? .unavailable("Starting")), color: color)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel((arrow == "↓" ? "Download " : "Upload ") + Shown.rate(reading ?? .unavailable("")).spoken())
    }

    private func interfaces(_ n: NetworkVitals?) -> some View {
        let active = (n?.interfaces ?? []).filter {
            ($0.downBytesPerSecond.value ?? 0) + ($0.upBytesPerSecond.value ?? 0) > 0 && $0.name != "lo0"
        }
        return VStack(alignment: .leading, spacing: 4) {
            SectionTitle("Interfaces")
            if active.isEmpty {
                // Unknown rates are not "no traffic": say nothing until there are two samples.
                if (n?.interfaces ?? []).contains(where: { $0.downBytesPerSecond.isAvailable }) {
                    QuietNote(text: "No interface is moving data right now.")
                }
            } else {
                ForEach(active.prefix(5)) { i in
                    HStack {
                        Text(i.displayName == i.name ? i.name : "\(i.displayName) (\(i.name))").foregroundStyle(Tokens.Palette.text1)
                        Spacer()
                        Text("↓ \(Shown.rate(i.downBytesPerSecond).inline)  ↑ \(Shown.rate(i.upBytesPerSecond).inline)")
                            .foregroundStyle(Tokens.Palette.text2).monospacedDigit()
                    }
                    .font(.system(size: 12))
                    .padding(.horizontal, 4)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

/// Download above the middle line and upload below it, each scaled to the larger peak.
struct MirroredGraph: View {
    var down: [Double?]
    var up: [Double?]
    var slots: Int

    var body: some View {
        let peak = max((down + up).compactMap { $0 }.max() ?? 1, 1_000)
        GeometryReader { proxy in
            VStack(spacing: 0) {
                Sparkline(values: down, color: Tokens.Palette.network, ceiling: peak * 1.1, slots: slots, fillOpacity: 0.18)
                    .frame(height: proxy.size.height / 2)
                Sparkline(values: up, color: Tokens.Palette.text2, ceiling: peak * 1.1, slots: slots, fillOpacity: 0.12)
                    .frame(height: proxy.size.height / 2)
                    .scaleEffect(x: 1, y: -1)
            }
        }
    }
}
