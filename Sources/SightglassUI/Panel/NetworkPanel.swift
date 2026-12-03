import SightglassEngine
import SightglassHistory
import SightglassNetwork
import SwiftUI

/// Network (DESIGN.md 7.5): how fast now, who is using it, where it goes. Flows, probes and link
/// details are read only while this panel (or the Network area) is open.
struct NetworkPanel: View {
    var model: AppModel
    var coordinator: PanelCoordinator
    var feed: NetworkPanelModel = .shared
    var explorer: NetworkExplorer = .shared
    /// Gallery only: draw the hero and graph from the fixture instead of the live sampler.
    var demo: NetworkDemoData.State? = nil
    @State private var range: GraphRange = .live
    @State private var mode: NetworkPanelModel.ListMode = .apps
    @State private var graphPlayhead = GraphPlayhead()
    @State private var baseline = BaselineLoader()
    /// 6 h, 24 h and 7 d come from recorded history, like the other panels.
    @State private var recorded = RecordedSeries()

    var body: some View {
        let s = model.snapshot
        // A render run draws the fixture everywhere, never this Mac's own network.
        // Under --demo the engine's own demo network is the one data set every screen reads.
        let fixture = (demo ?? (RenderPrefill.isRendering && !DemoMode.isOn ? .normal : nil)).map { NetworkPanelModel.demoVitals($0) }
        let n = fixture?.vitals ?? s?.network
        PanelFrame(module: .network, subtitle: subtitle(n), coordinator: coordinator,
                   condition: model.condition(for: .network), retry: { model.retry() }) {
            let sec_graph = Group {
                HStack(alignment: .firstTextBaseline, spacing: 18) {
                    rate("↓", n?.downBytesPerSecond, color: Tokens.Palette.network)
                    rate("↑", n?.upBytesPerSecond, color: nil)
                    Spacer()
                }
                .padding(.horizontal, 4)
                MirroredGraph(down: fixture?.down ?? (range.isRecorded ? recorded.values(.networkIn) : range.slice(model.history.networkDown)),
                              up: fixture?.up ?? (range.isRecorded ? recorded.values(.networkOut) : range.slice(model.history.networkUp)), slots: range.slots,
                              times: fixture == nil ? (range.isRecorded ? recorded.times : range.sliceTimes(model.history.times)) : [], playhead: graphPlayhead,
                              band: baseline.points)
                    .overlay { RecordedNote(series: recorded, range: range) }
                    .frame(height: 84 * Look.current.graphScale)
                    .background(Tokens.Palette.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .accessibilityElement()
                    .accessibilityLabel("Download above the line and upload below it, over \(range.spokenSpan)")
                PlayheadBar(playhead: graphPlayhead, model: model)
            }
            let sec_quality = Group {
                HStack(alignment: .top, spacing: 8) {
                    NetworkQualityCard(quality: feed.quality, latencies: feed.latencies, isActive: feed.isActive, dropsToday: feed.dropsToday, dns: feed.dnsTime, target: feed.targetSummary,
                                       offline: n?.primaryName == nil ? (n?.downBytesPerSecond.reason ?? String(localized: "No network connection")) : nil)
                    NetworkSpeedCard(history: feed.speed, running: feed.speedRunning, error: feed.speedError,
                                     linkRate: feed.link?.primaryLinkRate, offline: n?.primaryName == nil) { feed.runSpeedTest() }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            let sec_owners = Group {
                NetworkTrafficList(model: feed, mode: $mode)
            }
            let sec_usage = Group {
                NetworkUsageCard(usage: feed.usage)
            }
            let sec_facts = Group {
                KeyValueCard {
                    KeyValueRow(key: String(localized: "Interface"),
                                value: Shown(text: n?.primaryDisplayName.map { "\($0) (\(n?.primaryName ?? ""))" } ?? String(localized: "No default route")))
                    PermissionPrompt(kind: .location, center: .shared)
                    if let w = feed.link?.wifi {
                        KeyValueRow(key: String(localized: "Signal"), value: Shown.from(w.rssi, unit: "dBm") { String($0) },
                                    note: w.noise.value.map { "noise \($0)" })
                        KeyValueRow(key: String(localized: "Channel"), value: Shown.from(w.channel) { String($0) }, note: w.band.value)
                    }
                    KeyValueRow(key: String(localized: "Router"), value: n?.router.map { Shown(text: $0) } ?? .dash(String(localized: "No router reported")))
                    KeyValueRow(key: String(localized: "DNS"), value: (n?.dnsServers.isEmpty ?? true) ? .dash(String(localized: "No DNS servers reported")) : Shown(text: n!.dnsServers.prefix(2).joined(separator: " · ")))
                    // Offline, a tunnel answer beside dashes says nothing: it is a dash too.
                    KeyValueRow(key: String(localized: "Tunnel"), value: n?.primaryName == nil ? .dash(String(localized: "No network connection")) : tunnelShown(feed.tunnel))
                    if explorer.publicSettings.enabled {
                        KeyValueRow(key: String(localized: "Public IP"), value: Shown.from(explorer.publicAddress) { $0.address.description },
                                    note: explorer.publicAddress.value?.network)
                    }
                }
            }
            let sec_interfaces = Group {
                interfaces(n)
            }
            // Sections in the owner's order (Settings › Menu bar › Module panels).
            ForEach(model.settings.appearance.sections(.network).visible(.network), id: \.self) { section in
                switch section {
                case .graph: sec_graph
                case .quality: sec_quality
                case .owners: sec_owners
                case .usage: sec_usage
                case .facts: sec_facts
                case .interfaces: sec_interfaces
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
        .onAppear { feed.activate() }
        .task { await explorer.lookUpIfDue() }
        .onDisappear { feed.deactivate(); graphPlayhead.reset(); recorded.clear() }
        .onChange(of: range, initial: true) { _, new in
            graphPlayhead.reset()
            recorded.load([.networkIn, .networkOut], range: new, store: model.historyStore)
            baseline.load(.series(.networkIn), span: new.span, store: model.historyStore)
        }
    }

    private func subtitle(_ n: NetworkVitals?) -> String {
        guard let n else { return "" }
        return n.primaryDisplayName ?? String(localized: "Offline")
    }

    private func rate(_ arrow: String, _ reading: Reading<Double>?, color: Color?) -> some View {
        // Without a reading the arrow goes grey with its dash, never the live green.
        let live = reading?.value != nil
        return HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(arrow).font(Tokens.Typography.big).foregroundStyle(live ? (color ?? Tokens.Palette.text1) : Tokens.Palette.text3)
            ValueText(shown: .rate(reading ?? .unavailable("Starting")), color: color)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel((arrow == "↓" ? "Download " : "Upload ") + Shown.rate(reading ?? .unavailable("")).spoken())
    }

    private func interfaces(_ n: NetworkVitals?) -> some View {
        // Interfaces carrying traffic now, the primary one first.
        let active = (n?.interfaces ?? []).filter {
            $0.name != "lo0" && ($0.isPrimary || ($0.downBytesPerSecond.value ?? 0) + ($0.upBytesPerSecond.value ?? 0) > 0)
        }.sorted { $0.isPrimary && !$1.isPrimary }
        let shown = Array(active.prefix(5))
        let scale = max(shown.flatMap { [$0.downBytesPerSecond.value ?? 0, $0.upBytesPerSecond.value ?? 0] }.max() ?? 0, 10_000)
        return VStack(alignment: .leading, spacing: 4) {
            if !shown.isEmpty { SectionTitle("Interfaces") }
            ForEach(shown) { i in
                HStack(spacing: 10) {
                    Image(systemName: Self.symbol(i.displayName))
                        .symbolRenderingMode(.hierarchical)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(i.isPrimary ? Tokens.Palette.network : Tokens.Palette.text3)
                        .frame(width: 18)
                    Text(i.displayName == i.name ? i.name : i.displayName).foregroundStyle(Tokens.Palette.text1).lineLimit(1)
                        .help(i.name)
                    Spacer(minLength: 8)
                    DualMicroBars(down: i.downBytesPerSecond.value, up: i.upBytesPerSecond.value, scale: scale)
                        .frame(width: 64)
                    VStack(alignment: .trailing, spacing: 0) {
                        InlineValue(shown: .rate(i.downBytesPerSecond))
                        InlineValue(shown: .rate(i.upBytesPerSecond), color: Tokens.Palette.text2)
                    }
                    .font(.system(size: 10.5, weight: .medium))
                    .frame(width: 70, alignment: .trailing)
                }
                .font(.system(size: 12))
                .padding(.horizontal, 4)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(i.displayName): download \(Shown.rate(i.downBytesPerSecond).spoken()), upload \(Shown.rate(i.upBytesPerSecond).spoken())")
            }
        }
    }

    static func symbol(_ name: String) -> String {
        let lower = name.lowercased()
        if lower.contains("wi-fi") || lower.contains("wifi") { return "wifi" }
        if lower.contains("ethernet") || lower.contains("thunderbolt") || lower.contains("usb") { return "cable.connector.horizontal" }
        if lower.contains("vpn") || lower.contains("utun") { return "lock.shield" }
        return "network"
    }
}

/// Download above the middle line and upload below it, each scaled to the larger peak, with
/// gradient fills, a glowing newest point and hover scrubbing on download.
struct MirroredGraph: View {
    var down: [Double?]
    var up: [Double?]
    var slots: Int
    var times: [Date] = []
    var downColor: Color = Tokens.Palette.network
    var upColor: Color = Tokens.Palette.text2
    var floor: Double = 1_000
    var playhead: GraphPlayhead? = nil
    /// The usual download range for the shown stretch (DESIGN.md 15.4), in bytes per second.
    var band: [BaselineBandPoint] = []

    var body: some View {
        let peak = max(((down + up).compactMap { $0 }.max() ?? 1), floor, BaselineBands.top(band)) * 1.1
        let span = times.first.flatMap { first in times.last.map { DateInterval(start: first, end: max($0, first)) } }
        GeometryReader { proxy in
            ZStack {
                VStack(spacing: 0) {
                    ZStack {
                        if let span, !band.isEmpty {
                            BaselineBandView(steps: BaselineBands.place(band, range: span, ceiling: peak), color: downColor)
                                .help("Usual download for this hour on this Mac")
                        }
                        Sparkline(values: down, color: downColor, ceiling: peak, slots: slots, fillOpacity: 0.34)
                        GraphScrubber(values: down, times: times, slots: slots, ceiling: peak, color: downColor,
                                      format: { "↓ " + Format.rate(bytesPerSecond: $0).text }, playhead: playhead)
                    }
                    .frame(height: proxy.size.height / 2)
                    Sparkline(values: up, color: upColor, ceiling: peak, slots: slots, fillOpacity: 0.22)
                        .frame(height: proxy.size.height / 2)
                        .scaleEffect(x: 1, y: -1)
                        .allowsHitTesting(false)
                }
                Rectangle().fill(Tokens.Palette.line2).frame(height: 1).allowsHitTesting(false)
            }
        }
    }
}
