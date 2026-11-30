import SightglassEngine
import SightglassNetwork
import SwiftUI

/// Quality: rating, latency, jitter, loss, and a small latency line.
struct NetworkQualityCard: View {
    var quality: QualityReport?
    var latencies: [Double?]
    var isActive: Bool
    var dropsToday = 0
    var dns: Shown = .dash("Off")
    var target: Shown?
    /// Why nothing can be probed (no connection, Wi-Fi off), or nil.
    var offline: String? = nil

    var body: some View {
        let stats = quality?.routerStats
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Quality").capStyle()
                Spacer()
                if let stats { Chip(text: Self.label(stats.rating), style: Self.style(stats.rating)) }
            }
            if let stats {
                // Two by two: at the panel's half-card width four figures in a row wrapped "Latency".
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                    GridRow {
                        figure(String(localized: "Latency"), NetworkRows.milliseconds(stats.median))
                        figure(String(localized: "Jitter"), NetworkRows.milliseconds(stats.jitter))
                    }
                    GridRow {
                        figure(String(localized: "Loss"), stats.loss.map { Shown(text: Format.percent($0), unit: "%") } ?? .dash("Nothing sent"))
                        figure(String(localized: "DNS"), dns)
                    }
                }
                // Only once there is a line to read: two points made an orphan tick in the corner.
                if latencies.compactMap({ $0 }).count >= 10 {
                    LatencyLine(values: latencies)
                        .frame(height: 22)
                }
                if let target, target.text != String(localized: "Off") {
                    HStack {
                        Text("Internet").foregroundStyle(Tokens.Palette.text3)
                        Spacer()
                        InlineValue(shown: target)
                    }
                    .font(Tokens.Typography.small)
                    .help(target.state == .estimated ? "Routed through a tunnel: the tunnel app may answer itself" : "")
                }
                Text(dropsToday == 0 ? "No drops today" : "\(dropsToday) drops today")
                    .font(Tokens.Typography.small)
                    .foregroundStyle(dropsToday == 0 ? Tokens.Palette.text3 : Tokens.Palette.warn)
                    .help("Probes go to the router \(quality?.router?.description ?? "")")
            } else {
                QuietNote(text: offline ?? (isActive ? String(localized: "Probing") : String(localized: "Probe runs while open")))
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .card(radius: 12)
    }

    private func figure(_ title: String, _ shown: Shown) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3).lineLimit(1).fixedSize()
            ValueText.mid(shown)
        }
        .fixedSize()
    }

    static func label(_ r: QualityRating) -> String {
        switch r {
        case .good: String(localized: "Good")
        case .fair: String(localized: "Fair")
        case .poor: String(localized: "Poor")
        case .down: String(localized: "Down")
        case .unknown: "—"
        }
    }

    static func style(_ r: QualityRating) -> Chip.Style {
        switch r {
        case .good: .ok
        case .fair: .warn
        case .poor, .down: .crit
        case .unknown: .plain
        }
    }
}

/// Speed: the last result, the test history, the link rate beside it, and Run test.
struct NetworkSpeedCard: View {
    var history: SpeedTestHistory
    var running: Bool
    var error: String?
    var linkRate: Reading<UInt64>?
    var offline = false
    var run: () -> Void

    var body: some View {
        let last = history.results.last
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Speed").capStyle()
                Spacer()
                // A plain text button: the bordered one was cut at the card's edge at panel width.
                Button(running ? String(localized: "Testing…") : String(localized: "Run test"), action: run)
                    .buttonStyle(.plain)
                    .font(Tokens.Typography.smallSemibold)
                    .foregroundStyle(running || offline ? Tokens.Palette.text3 : Tokens.Palette.accentText)
                    .lineLimit(1).fixedSize()
                    .disabled(running || offline)
                    .help("Loads the connection for about 15 seconds")
            }
            // Side by side where they fit; stacked in wider figure faces, never clipped.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    figure("↓", Self.mbps(last?.downloadBitsPerSecond))
                    figure("↑", Self.mbps(last?.uploadBitsPerSecond))
                    Spacer(minLength: 0)
                }
                VStack(alignment: .leading, spacing: 2) {
                    figure("↓", Self.mbps(last?.downloadBitsPerSecond))
                    figure("↑", Self.mbps(last?.uploadBitsPerSecond))
                }
            }
            if history.results.count > 2 {
                Sparkline(values: history.results.map(\.downloadBitsPerSecond), color: Tokens.Palette.network, ceiling: nil,
                          slots: history.capacity, fillOpacity: 0.2)
                    .frame(height: 18)
                    .accessibilityLabel("Download over the last \(history.results.count) tests")
            }
            if let at = last?.endedAt ?? last?.startedAt {
                HStack(spacing: 4) {
                    Text("Tested").foregroundStyle(Tokens.Palette.text3)
                    Text(at, format: .relative(presentation: .named)).foregroundStyle(Tokens.Palette.text2)
                }
                .font(Tokens.Typography.small).lineLimit(1)
            }
            if let rpm = last?.responsivenessRPM {
                HStack(spacing: 4) {
                    Text("Responsiveness").foregroundStyle(Tokens.Palette.text3)
                    InlineValue(shown: Shown(text: Format.grouped(Int(rpm.rounded())), unit: "RPM"))
                }
                .font(Tokens.Typography.small).lineLimit(1)
                .help("Round trips per minute while the connection is loaded: higher is better")
            }
            HStack(spacing: 4) {
                Text("Link").foregroundStyle(Tokens.Palette.text3)
                InlineValue(shown: linkRate.map { r in Shown.from(r, unit: "Mb/s") { Format.trimmed(Double($0) / 1e6) } } ?? .dash("No link"))
            }
            .font(Tokens.Typography.small).lineLimit(1)
            if let error {
                QuietNote(text: error)
            } else if let notes = last?.caveats, !notes.isEmpty {
                Text(last?.proxied == true ? "Through a proxy" : "Via loopback")
                    .font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.warn).help(notes.joined(separator: " "))
            } else if last == nil, !running {
                QuietNote(text: String(localized: "No test yet"))
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .card(radius: 12)
    }

    private func figure(_ arrow: String, _ shown: Shown) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 2) {
            Text(arrow).font(Tokens.Typography.figure(15)).foregroundStyle(Tokens.Palette.text2)
            ValueText(shown: shown, font: Tokens.Typography.figure(17), size: 17, tracking: Tokens.Typography.midTracking)
        }
        .fixedSize()
    }

    static func mbps(_ bits: Double?) -> Shown {
        guard let bits else { return .dash("No test yet") }
        return Shown(text: Format.trimmed(bits / 1e6), unit: "Mb/s")
    }
}

/// The Apps | Sites list: rate now, total today, share, each row opening into the other dimension.
struct NetworkTrafficList: View {
    var model: NetworkPanelModel
    @Binding var mode: NetworkPanelModel.ListMode
    var limit = 5
    @State private var open: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionTitle(title: String(localized: "Who is using it")) {
                Segmented(options: [(.apps, "Apps", true), (.sites, "Sites", true)], selection: $mode, label: String(localized: "List"))
            }
            if let note = model.tunnelNote, mode == .sites || open != nil {
                Text("≈ \(note)").font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2).padding(.horizontal, 4)
            }
            if let state = model.listState(mode) {
                QuietNote(text: state)
            } else {
                ForEach(model.rows(mode).prefix(limit)) { row in
                    rowView(row)
                }
            }
        }
    }

    private func rowView(_ row: TrafficRow) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                open = open == row.id ? nil : row.id
            } label: {
                HStack(spacing: 8) {
                    if let kind = row.kind {
                        OwnerIcon(owner: Owner(id: OwnerID(kind: kind, key: row.id), name: row.name, bundlePath: row.bundlePath), size: 20)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text((row.isEstimated ? "≈ " : "") + row.name).foregroundStyle(Tokens.Palette.text1).lineLimit(1).truncationMode(.middle)
                        ShareBar(fraction: row.share, color: Tokens.Palette.network, height: 3)
                    }
                    Spacer(minLength: 8)
                    // The figure beside the bar is the bar's own measure: the total today. The rate now sits under it.
                    VStack(alignment: .trailing, spacing: 0) {
                        Text(NetworkRows.bytes(row.total))
                        Text(NetworkRows.rateText(row.rate)).foregroundStyle(Tokens.Palette.text3)
                    }
                    .font(.system(size: 10.5, weight: .medium)).monospacedDigit()
                    .frame(width: 78, alignment: .trailing)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(row.name), \(NetworkRows.bytes(row.total)) today, \(Format.percent(row.share)) percent")
            if open == row.id {
                ForEach(row.children) { child in
                    HStack {
                        Text((child.isEstimated ? "≈ " : "") + child.name).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Text(NetworkRows.bytes(child.total)).monospacedDigit()
                    }
                    .font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2)
                    .padding(.leading, 28)
                }
                if row.children.isEmpty { QuietNote(text: String(localized: "Nothing recorded")).padding(.leading, 24) }
            }
        }
        .font(.system(size: 12))
        .padding(.horizontal, 4)
    }
}

/// Usage today, this week, this month, by interface.
struct NetworkUsageCard: View {
    var usage: [UsagePeriod]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionTitle("Usage")
            if usage.isEmpty || usage.allSatisfy({ $0.total.totalBytes == 0 }) {
                QuietNote(text: String(localized: "Counted while Sightglass is open"))
            } else {
                let shown = NetworkRows.visibleUsage(usage)
                let interfaces = NetworkRows.showsInterfaces(shown)
                ForEach(shown) { p in
                    HStack {
                        Text(p.label).foregroundStyle(Tokens.Palette.text2).lineLimit(1).fixedSize().frame(minWidth: 46, alignment: .leading)
                        Text(Format.bytes(p.total.totalBytes).text).monospacedDigit().foregroundStyle(Tokens.Palette.text1)
                        Spacer()
                        if interfaces {
                            Text(p.byInterface.prefix(2).map { "\($0.name) \(Format.bytes($0.amount.totalBytes).text)" }.joined(separator: " · "))
                                .foregroundStyle(Tokens.Palette.text3).lineLimit(1)
                        }
                    }
                    .font(.system(size: 12))
                    .padding(.horizontal, 4)
                    .help(p.since.map { String(localized: "Recorded since \($0.formatted(date: .abbreviated, time: .shortened))") } ?? "")
                }
            }
        }
    }
}

/// The tunnel as a best guess, naming the app behind it.
func tunnelShown(_ tunnel: Reading<TunnelState>) -> Shown {
    guard let t = tunnel.value else { return .dash(tunnel.reason ?? "Not checked") }
    // "None" is a plain answer: the ≈ belongs to a tunnel that was inferred, not to its absence.
    guard t.active else { return Shown(text: String(localized: "None")) }
    let who = t.serviceName ?? t.owner?.processName ?? "On"
    return Shown(text: "\(who)\(t.interface.map { " · \($0)" } ?? "")", state: .estimated)
}
