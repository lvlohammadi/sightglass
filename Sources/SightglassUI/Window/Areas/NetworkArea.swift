import SightglassEngine
import SightglassNetwork
import SwiftUI

/// Network area (DESIGN.md 8.2): the traffic explorer with three views of the same data, interfaces,
/// quality and speed history, usage, link and address cards, and the privacy controls.
struct NetworkArea: View {
    var model: AppModel
    var feed: NetworkPanelModel = .shared
    @Bindable var explorer: NetworkExplorer = .shared

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            explorerSection
            HStack(alignment: .top, spacing: 12) {
                NetworkQualityCard(quality: feed.quality, latencies: feed.latencies, isActive: feed.isActive, dropsToday: feed.dropsToday, dns: feed.dnsTime, target: feed.targetSummary)
                NetworkSpeedCard(history: feed.speed, running: feed.speedRunning, error: feed.speedError,
                                 linkRate: feed.link?.primaryLinkRate) { feed.runSpeedTest() }
            }
            .fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 12) {
                NetworkUsageCard(usage: feed.usage).padding(10).frame(maxWidth: .infinity, alignment: .topLeading).card(radius: 12)
                interfacesCard
            }
            HStack(alignment: .top, spacing: 12) {
                NetworkLinkCard(link: feed.link, tunnel: feed.tunnel)
                NetworkPublicAddressCard(explorer: explorer)
            }
            NetworkDNSHostCard(feed: feed)
            NetworkPrivacyCard(feed: feed)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .onAppear { feed.activate() }
        .onDisappear { feed.deactivate() }
        .task(id: "\(explorer.range.rawValue)\(explorer.grouping.rawValue)") { await explorer.refresh() }
    }

    private var explorerSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Segmented(options: NetworkExplorer.View.allCases.map { ($0, $0.label, true) }, selection: $explorer.view, label: String(localized: "View"))
                Spacer()
                if explorer.view == .sites {
                    Toggle("Group by domain", isOn: Binding(get: { explorer.grouping == .registrableDomain },
                                                            set: { explorer.grouping = $0 ? .registrableDomain : .fullName }))
                        .toggleStyle(.visibleCheckbox).controlSize(.small)
                }
                Segmented(options: NetworkExplorer.Range.allCases.map { ($0, $0.label, true) }, selection: $explorer.range, label: String(localized: "Range"))
            }
            if let note = feed.tunnelNote, explorer.view != .apps {
                Text("≈ \(note)").font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2)
            }
            if explorer.view == .connections {
                NetworkConnectionsTable(connections: feed.sample?.connections)
            } else {
                let rows = explorer.rows(sample: feed.sample)
                if rows.isEmpty {
                    QuietNote(text: feed.listState(explorer.view == .apps ? .apps : .sites) ?? String(localized: "Nothing recorded in this range"))
                } else {
                    VStack(spacing: 2) {
                        ForEach(rows) { row in
                            NetworkExplorerRow(row: row, excluded: feed.privacy.excludedApps.contains(row.id), isApp: explorer.view == .apps) {
                                feed.toggleExclusion(row.id)
                            }
                        }
                    }
                }
            }
        }
        .padding(12)
        .card(radius: Tokens.Radius.md)
    }

    private var interfacesCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionTitle(String(localized: "Interfaces"))
            let rows = feed.sample?.reconciliation ?? []
            // The last sample's window as rates: these are per second, not totals beside Usage.
            let seconds = max(feed.sample?.windowSeconds ?? 1, 0.001)
            if rows.isEmpty { QuietNote(text: feed.isActive ? String(localized: "Starting") : String(localized: "Open to start")) }
            ForEach(rows) { r in
                HStack {
                    Text(r.displayName == r.interface ? r.interface : "\(r.displayName) (\(r.interface))").foregroundStyle(Tokens.Palette.text1)
                    Spacer()
                    Text("↓ \(Format.rate(bytesPerSecond: Double(r.measuredRx) / seconds).panel.text)  ↑ \(Format.rate(bytesPerSecond: Double(r.measuredTx) / seconds).panel.text)").monospacedDigit()
                    Text(r.attributionAvailable ? String(localized: "not attributed \(Format.rate(bytesPerSecond: Double(max(0, r.remainderRx + r.remainderTx)) / seconds).panel.text)")
                                                : String(localized: "per-app data unavailable"))
                        .foregroundStyle(Tokens.Palette.text3).monospacedDigit()
                }
                .font(.system(size: 12)).padding(.horizontal, 4)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .card(radius: 12)
    }
}

/// One explorer row: name, share, total; opens into the other dimension; apps can be excluded.
struct NetworkExplorerRow: View {
    var row: TrafficRow
    var excluded: Bool
    var isApp: Bool
    var toggleExclusion: () -> Void
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 10) {
                Button { open.toggle() } label: {
                    Image(systemName: open ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .semibold)).frame(width: 10)
                }
                .buttonStyle(.plain).foregroundStyle(Tokens.Palette.text3)
                .accessibilityLabel(open ? String(localized: "Hide what \(row.name) is made of") : String(localized: "Show what \(row.name) is made of"))
                if let kind = row.kind {
                    OwnerIcon(owner: Owner(id: OwnerID(kind: kind, key: row.id), name: row.name, bundlePath: row.bundlePath), size: 18)
                }
                Text((row.isEstimated ? "≈ " : "") + row.name).foregroundStyle(excluded ? Tokens.Palette.text3 : Tokens.Palette.text1)
                    .lineLimit(1).truncationMode(.middle).frame(width: 260, alignment: .leading)
                ShareBar(fraction: row.share, color: Tokens.Palette.network, height: 4)
                // The bar's own measure beside it; the rate now after.
                Text(NetworkRows.bytes(row.total)).monospacedDigit().frame(width: 80, alignment: .trailing)
                Text(NetworkRows.rateText(row.rate))
                    .monospacedDigit().foregroundStyle(Tokens.Palette.text3).frame(width: 90, alignment: .trailing)
                if isApp {
                    Button(excluded ? "Include" : "Exclude", action: toggleExclusion).controlSize(.mini)
                        .help("Excluded apps keep their totals but no sites")
                }
            }
            if open {
                ForEach(row.children) { c in
                    HStack {
                        Text((c.isEstimated ? "≈ " : "") + c.name).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Text(NetworkRows.bytes(c.total)).monospacedDigit()
                    }
                    .font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2).padding(.leading, 20)
                }
            }
        }
        .font(.system(size: 12))
        .padding(.vertical, 3)
    }
}

/// By connection: one row per flow.
struct NetworkConnectionsTable: View {
    var connections: Reading<[ConnectionTraffic]>?

    var body: some View {
        if let list = connections?.value {
            VStack(alignment: .leading, spacing: 2) {
                if list.isEmpty { QuietNote(text: String(localized: "No connections right now")) }
                ForEach(list.prefix(60)) { c in
                    HStack(spacing: 8) {
                        Text(c.app.name).foregroundStyle(Tokens.Palette.text1).frame(width: 150, alignment: .leading).lineLimit(1)
                        Text(c.transport.rawValue).foregroundStyle(Tokens.Palette.text3).frame(width: 30, alignment: .leading)
                        // The site gives way first: at the narrowest window the fixed columns left the
                        // totals too little room and they wrapped onto a second line.
                        Text((c.site.isEstimated ? "≈ " : "") + c.site.label).lineLimit(1).truncationMode(.middle)
                            .frame(minWidth: 150, maxWidth: 240, alignment: .leading)
                        Text(c.interface ?? "—").foregroundStyle(Tokens.Palette.text3).frame(width: 50, alignment: .leading)
                        Text(c.isClosed ? String(localized: "closed") : (c.tcpState ?? "")).foregroundStyle(Tokens.Palette.text3).frame(width: 80, alignment: .leading)
                        Spacer()
                        Text("↓ \(Format.bytes(c.total.rxBytes).text)  ↑ \(Format.bytes(c.total.txBytes).text)").monospacedDigit()
                            .lineLimit(1).frame(width: 150, alignment: .trailing)
                    }
                    .font(Tokens.Typography.small)
                }
            }
        } else {
            QuietNote(text: connections?.reason ?? String(localized: "Starting"))
        }
    }
}

/// Wi-Fi and addresses; the network name behind the Location permission.
struct NetworkLinkCard: View {
    var link: LinkDetails?
    var tunnel: Reading<TunnelState>

    var body: some View {
        KeyValueCard {
            SectionTitle(String(localized: "Link"))
            if let w = link?.wifi {
                KeyValueRow(key: String(localized: "Network"), value: Shown.from(w.networkName) { $0 })
                KeyValueRow(key: String(localized: "Signal"), value: Shown.from(w.rssi, unit: "dBm") { String($0) }, note: w.noise.value.map { String(localized: "noise \($0)") })
                KeyValueRow(key: String(localized: "Channel"), value: Shown.from(w.channel) { String($0) }, note: [w.band.value, w.widthMHz.value.map { "\($0) MHz" }].compactMap { $0 }.joined(separator: " · "))
                KeyValueRow(key: String(localized: "Security"), value: Shown.from(w.security) { $0 })
            }
            ForEach((link?.ethernetSpeeds ?? [:]).sorted(by: { $0.key < $1.key }), id: \.key) { name, speed in
                KeyValueRow(key: name, value: Shown(text: Format.trimmed(Double(speed) / 1e6), unit: "Mb/s"))
            }
            KeyValueRow(key: String(localized: "Link rate"), value: link.map { l in Shown.from(l.primaryLinkRate, unit: "Mb/s") { Format.trimmed(Double($0) / 1e6) } } ?? .dash(String(localized: "Not read yet")))
            let addresses = (link?.addresses ?? []).filter { $0.interface == link?.primaryInterface && $0.address.scope != .linkLocal }
            KeyValueRow(key: String(localized: "Address"), value: addresses.isEmpty ? .dash(String(localized: "No address")) : Shown(text: addresses.map { "\($0.address)/\($0.prefixLength)" }.joined(separator: ", ")))
            KeyValueRow(key: String(localized: "Router"), value: link?.routerIPv4.map { Shown(text: $0.description) } ?? .dash(String(localized: "No router")))
            KeyValueRow(key: "DNS", value: (link?.dnsServers.isEmpty ?? true) ? .dash(String(localized: "No DNS servers")) : Shown(text: link!.dnsServers.map(\.description).joined(separator: ", ")))
            KeyValueRow(key: String(localized: "Tunnel"), value: tunnelShown(tunnel))
        }
    }
}

/// Public address: only when its switch is on, and only the URL the user typed is called.
struct NetworkPublicAddressCard: View {
    @Bindable var explorer: NetworkExplorer
    @State private var choice = ""
    @State private var urlText = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionTitle(title: String(localized: "Public address")) {
                DrawnSwitch(isOn: $explorer.publicSettings.enabled, label: String(localized: "Public address lookup"))
            }
            if explorer.publicSettings.enabled {
                Picker("Lookup", selection: $choice) {
                    Text("Choose a service").tag("")
                    ForEach(NetworkExplorer.services, id: \.name) { Text($0.name).tag($0.url.absoluteString) }
                    Text("Custom URL").tag("custom")
                }
                .controlSize(.small)
                .onChange(of: choice) { _, value in
                    guard value != "custom" else { return }
                    explorer.publicSettings.url = URL(string: value)
                    Task { await explorer.lookUpPublicAddress() }
                }
                if choice == "custom" {
                    TextField("https://… (answers JSON)", text: $urlText)
                        .textFieldStyle(.roundedBorder).controlSize(.small)
                        .onSubmit {
                            explorer.publicSettings.url = URL(string: urlText)
                            Task { await explorer.lookUpPublicAddress() }
                        }
                }
                if let info = explorer.publicAddress.value {
                    KeyValueRow(key: String(localized: "Address"), value: Shown(text: info.address.description, state: .estimated))
                    // A service that names no place leaves a dash with the reason, not an empty value.
                    let place = [info.city, info.country].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
                    KeyValueRow(key: String(localized: "Place"), value: place.isEmpty ? .dash(String(localized: "Not given")) : Shown(text: place, state: .estimated))
                    KeyValueRow(key: String(localized: "Operator"), value: info.network.map { Shown(text: $0, state: .estimated) } ?? .dash(String(localized: "Not given")))
                } else {
                    QuietNote(text: explorer.publicAddress.reason ?? "")
                }
            } else {
                QuietNote(text: String(localized: "Off"))
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .card(radius: 12)
        .onAppear {
            let current = explorer.publicSettings.url?.absoluteString ?? ""
            if current.isEmpty { choice = "" } else if NetworkExplorer.services.contains(where: { $0.url.absoluteString == current }) { choice = current } else { choice = "custom"; urlText = current }
        }
        .task { await explorer.lookUpIfDue() }
    }
}

/// Site history length, off, clear; per-app exclusion is on each app row.
struct NetworkPrivacyCard: View {
    @Bindable var feed: NetworkPanelModel

    var body: some View {
        HStack(spacing: 12) {
            Text("Site history").capStyle()
            Picker("", selection: Binding(get: { Self.tag(feed.privacy.siteHistory) }, set: { feed.privacy.siteHistory = Self.history($0) })) {
                Text("Off").tag(0)
                Text("24 h").tag(24)
                Text("7 days").tag(24 * 7)
                Text("30 days").tag(24 * 30)
            }
            .labelsHidden().frame(width: 110).controlSize(.small)
            Button("Clear sites") { feed.clearSites() }.controlSize(.small)
            Spacer()
            Text("\(feed.privacy.excludedApps.count) apps excluded").font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3)
        }
        .padding(10)
        .card(radius: 12)
    }

    static func tag(_ h: PrivacySettings.SiteHistory) -> Int {
        switch h {
        case .off: 0
        case .hours(let n): n
        case .keep: 24 * 30
        }
    }

    static func history(_ tag: Int) -> PrivacySettings.SiteHistory { tag == 0 ? .off : .hours(tag) }
}

/// What the quality probe reaches beyond the router: a public target (drops past the router show)
/// and a host whose lookup is timed. Both off until set; both go out of this Mac.
struct NetworkDNSHostCard: View {
    @Bindable var feed: NetworkPanelModel
    @State private var text = ""
    @State private var target = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Text("Public target").capStyle().frame(width: 120, alignment: .leading)
                TextField("Off", text: $target)
                    .textFieldStyle(.roundedBorder).controlSize(.small).frame(width: 200)
                    .onSubmit { feed.publicTarget = target }
                InlineValue(shown: feed.targetSummary)
                Spacer()
            }
            HStack(spacing: 12) {
                Text("DNS test host").capStyle().frame(width: 120, alignment: .leading)
                TextField("Off", text: $text)
                    .textFieldStyle(.roundedBorder).controlSize(.small).frame(width: 200)
                    .onSubmit { feed.dnsHost = text }
                InlineValue(shown: feed.dnsTime)
                Spacer()
            }
            Text("Probes go out of this Mac every few seconds while Sightglass is open").font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3)
        }
        .padding(10)
        .card(radius: 12)
        .onAppear { text = feed.dnsHost ?? ""; target = feed.publicTarget ?? "" }
    }
}
