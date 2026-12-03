import Foundation
import SightglassEngine

/// Terminal text for the `net` commands.
enum NetworkText {
    static let dash = "—"

    struct Table {
        var headers: [String]
        var rightAligned: Set<Int>
        var rows: [[String]] = []
        var maxWidth = 44

        init(_ headers: [String], right: Set<Int> = []) { self.headers = headers; self.rightAligned = right }

        mutating func add(_ row: [String]) { rows.append(row) }

        func render() -> String {
            let all = [headers] + rows
            let fitted = all.map { row in row.map { $0.count > maxWidth ? String($0.prefix(maxWidth - 1)) + "…" : $0 } }
            var widths = [Int](repeating: 0, count: headers.count)
            for row in fitted { for (i, cell) in row.enumerated() where i < widths.count { widths[i] = max(widths[i], cell.count) } }
            return fitted.map { row in
                row.enumerated().map { i, cell in
                    let pad = String(repeating: " ", count: max(0, widths[i] - cell.count))
                    return rightAligned.contains(i) ? pad + cell : cell + pad
                }.joined(separator: "  ").trimmingCharacters(in: .whitespaces)
            }.joined(separator: "\n")
        }
    }

    static func bytes(_ b: UInt64) -> String { Format.bytes(b).text }

    static func rate(_ r: TrafficRate?, rx: Bool) -> String {
        guard let r else { return dash }
        return Format.rate(bytesPerSecond: rx ? r.rxBytesPerSecond : r.txBytesPerSecond).text
    }

    static func signed(_ v: Int64) -> String {
        v < 0 ? "−" + bytes(UInt64(-v)) : bytes(UInt64(v))
    }

    static func unavailable<T>(_ reading: Reading<T>) -> String? {
        reading.reason.map { "\(dash) \($0)" }
    }

    // MARK: Overview

    static func overview(_ s: NetworkSample, link: LinkDetails, tunnel: Reading<TunnelState>, count: Int) -> String {
        var lines: [String] = []
        let primary = link.primaryInterface.map { "\(link.primaryDisplayName ?? $0) (\($0))" } ?? "no default route"
        var linkLine = "Link      \(primary)"
        if let rate = link.primaryLinkRate.value { linkLine += "   link rate \(Format.trimmed(Double(rate) / 1e6)) Mbit/s" }
        lines.append(linkLine)
        if let w = link.wifi {
            let parts = [
                w.rssi.value.map { "signal \($0) dBm" }, w.noise.value.map { "noise \($0) dBm" },
                w.channel.value.map { "channel \($0)" }, w.band.value, w.widthMHz.value.map { "\($0) MHz" },
                w.transmitRateMbps.value.map { "tx \(Format.trimmed($0)) Mbit/s" }, w.security.value,
            ].compactMap { $0 }
            lines.append("Wi-Fi     " + (parts.isEmpty ? (w.rssi.reason ?? dash) : parts.joined(separator: " · ")))
            lines.append("          network name: " + (w.networkName.value ?? "\(dash) \(w.networkName.reason ?? "")"))
        }
        for (name, speed) in link.ethernetSpeeds.sorted(by: { $0.key < $1.key }) {
            lines.append("Ethernet  \(name) \(Format.trimmed(Double(speed) / 1e6)) Mbit/s")
        }
        lines.append("Router    \(link.routerIPv4?.description ?? dash)\(link.routerIPv6.map { "  ·  \($0)" } ?? "")")
        lines.append("DNS       \(link.dnsServers.isEmpty ? dash : link.dnsServers.map(\.description).joined(separator: ", "))")
        let addresses = link.addresses.filter { $0.interface == link.primaryInterface && $0.address.scope != .linkLocal }
        lines.append("Address   \(addresses.isEmpty ? dash : addresses.map { "\($0.address)/\($0.prefixLength)" }.joined(separator: ", "))")
        lines.append(tunnelLine(tunnel))
        lines.append("")

        var table = Table(["INTERFACE", "KIND", "DOWN", "UP"], right: [2, 3])
        for i in s.interfaces where i.window.totalBytes > 0 || i.isPrimary {
            table.add([i.interface + (i.isPrimary ? " *" : ""), i.kind.rawValue, rate(i.rate, rx: true), rate(i.rate, rx: false)])
        }
        lines.append(table.render())
        lines.append("")
        lines.append(apps(s, count: min(count, 8)))
        return lines.joined(separator: "\n")
    }

    static func tunnelLine(_ tunnel: Reading<TunnelState>) -> String {
        guard let t = tunnel.value else { return "Tunnel    \(dash) \(tunnel.reason ?? "")" }
        guard t.active else { return "Tunnel    ≈ none detected (\(t.evidence.joined(separator: "; ")))" }
        var text = "Tunnel    ≈ active on \(t.interface ?? "?")"
        if let name = t.serviceName { text += ", VPN \"\(name)\"" }
        if let owner = t.owner { text += ", held by \(owner.processName) (pid \(owner.pid))" }
        text += t.fullTunnel ? ", carries all internet traffic" :
            t.publicDestinationsThroughTunnel > 0 ? ", carries \(t.publicDestinationsThroughTunnel) of \(t.publicDestinationsTested) tested destinations" :
            ", split tunnel"
        return text + "  (best guess)"
    }

    static func footer(_ s: NetworkSample) -> String {
        var lines: [String] = []
        if let w = s.windowSeconds { lines.append(String(format: "Window %.2f s, %d flows. Payload bytes per flow; interface counters include headers.", w, s.flowCount)) }
        var table = Table(["INTERFACE", "MEASURED ↓", "ATTRIBUTED ↓", "REMAINDER ↓", "MEASURED ↑", "ATTRIBUTED ↑", "REMAINDER ↑", "≈HEADERS ↓/↑"],
                          right: [1, 2, 3, 4, 5, 6, 7])
        for r in s.reconciliation {
            table.add([r.interface, bytes(r.measuredRx), bytes(r.attributedRx), signed(r.remainderRx),
                       bytes(r.measuredTx), bytes(r.attributedTx), signed(r.remainderTx),
                       "\(bytes(r.estimatedHeadersRx))/\(bytes(r.estimatedHeadersTx))"])
        }
        if !s.reconciliation.isEmpty {
            lines.append("")
            lines.append(table.render())
            if s.unboundAttributed.totalBytes > 0 {
                lines.append("Also attributed but not placeable on one interface (unconnected UDP, mixed media): ↓ \(bytes(s.unboundAttributed.rxBytes)) ↑ \(bytes(s.unboundAttributed.txBytes)); these sit inside some interface's remainder.")
            }
            lines.append("Remainder = measured − attributed: headers, acknowledgements, other users' and root's processes,")
            lines.append("Network.framework's own-stack flows. Per-app rows plus the remainder equal the interface exactly.")
        }
        return lines.joined(separator: "\n")
    }

    // MARK: Views

    static func apps(_ s: NetworkSample, count: Int) -> String {
        guard let apps = s.apps.value else { return unavailable(s.apps) ?? dash }
        var table = Table(["APP", "KIND", "DOWN", "UP", "↓ WINDOW", "↑ WINDOW", "TOP SITES"], right: [2, 3, 4, 5])
        table.maxWidth = 60
        for a in apps.prefix(count) {
            let sites = a.sites.prefix(3).map { ($0.item.isEstimated ? "≈" : "") + $0.item.label }.joined(separator: ", ")
            table.add([a.app.name, a.app.kind.rawValue, rate(a.rate, rx: true), rate(a.rate, rx: false),
                       bytes(a.amount.rxBytes), bytes(a.amount.txBytes), sites])
        }
        let more = apps.count > count ? "\n… \(apps.count - count) more apps" : ""
        return (apps.isEmpty ? "No app moved bytes in this window." : table.render()) + more + "\n" + footer(s)
    }

    static func sites(_ s: NetworkSample, count: Int) -> String {
        guard let sites = s.sites.value else { return unavailable(s.sites) ?? dash }
        var table = Table(["SITE", "NAME FROM", "DOWN", "UP", "↓ WINDOW", "↑ WINDOW", "APPS"], right: [2, 3, 4, 5])
        table.maxWidth = 60
        for site in sites.prefix(count) {
            let source = site.site.nameSource?.rawValue ?? (site.site.role?.rawValue ?? "address only")
            table.add([(site.site.isEstimated ? "≈" : "") + site.site.label, source, rate(site.rate, rx: true), rate(site.rate, rx: false),
                       bytes(site.amount.rxBytes), bytes(site.amount.txBytes),
                       site.apps.prefix(3).map(\.item.name).joined(separator: ", ")])
        }
        let more = sites.count > count ? "\n… \(sites.count - count) more sites" : ""
        return (sites.isEmpty ? "No site moved bytes in this window." : table.render()) + more
            + "\nHost names appear only where this Mac reported one; otherwise the address is shown. No reverse lookups.\n" + footer(s)
    }

    static func connections(_ s: NetworkSample, count: Int) -> String {
        guard let flows = s.connections.value else { return unavailable(s.connections) ?? dash }
        var table = Table(["APP", "PID", "PROTO", "REMOTE", "IF", "STATE", "↓ WINDOW", "↑ WINDOW", "↓ TOTAL", "↑ TOTAL"],
                          right: [1, 6, 7, 8, 9])
        for c in flows.prefix(count) {
            table.add([c.app.name, String(c.pid), c.transport.rawValue, c.site.label == c.remote.address?.description ? c.remote.description : "\(c.remote) \(c.site.role.map { "(\($0.rawValue))" } ?? "")",
                       c.interface ?? dash, c.isClosed ? "closed" : (c.tcpState ?? ""), bytes(c.window.rxBytes), bytes(c.window.txBytes),
                       bytes(c.total.rxBytes), bytes(c.total.txBytes)])
        }
        let more = flows.count > count ? "\n… \(flows.count - count) more connections" : ""
        return table.render() + more + "\n" + footer(s)
    }

    // MARK: Quality and speed

    static func ms(_ seconds: Double?) -> String {
        guard let seconds else { return dash }
        return String(format: "%.2f ms", seconds * 1000)
    }

    static func quality(_ r: QualityReport) -> String {
        var table = Table(["TARGET", "SENT", "LOST", "MIN", "MEDIAN", "MEAN", "MAX", "JITTER", "RATING"], right: [1, 2, 3, 4, 5, 6, 7])
        // Why a row has no figures or only losses: the probes could not be sent. Said below the table.
        var reasons: [String] = []
        func add(_ label: String, _ s: QualityStats?, _ error: String?) {
            guard let s else { return }
            if let error { reasons.append("\(label.trimmingCharacters(in: .whitespaces)): \(dash) \(error)") }
            guard s.sent > 0 else {
                // Nothing could be probed: no count and no rating to show, only the reason.
                table.add([label] + [String](repeating: dash, count: 8))
                return
            }
            table.add([label, String(s.sent), s.loss.map { String(format: "%.0f%%", $0 * 100) } ?? dash, ms(s.minimum), ms(s.median),
                       ms(s.mean), ms(s.maximum), ms(s.jitter), s.rating.rawValue])
        }
        add("router \(r.router?.description ?? "")", r.routerStats, r.routerProbeError)
        add("\(r.publicTarget ?? "") \(r.publicAddress.map { "(\($0))" } ?? "")", r.publicStats, r.publicProbeError)
        // A target whose name did not resolve keeps its row: a dash, and the reason below the table.
        if r.publicStats == nil, let target = r.publicTarget, r.publicTargetError != nil {
            table.add([target] + [String](repeating: dash, count: 8))
        }
        var lines = [table.render()]
        if let reason = r.publicTargetError { lines.append("\(dash) \(reason)") }
        lines += reasons
        if r.publicStats != nil, let path = r.publicPathInterface {
            lines.append(r.publicPathIsTunnel
                ? "The target is routed through the tunnel \(path): the tunnel app may answer itself, so this is not internet latency."
                : "The target is routed through \(path).")
        }
        if !r.dnsSeconds.isEmpty {
            lines.append(String(format: "DNS lookup: median %.2f ms over %d lookups (cached answers are fast).",
                                NetworkVerify.median(r.dnsSeconds) * 1000, r.dnsSeconds.count))
        }
        lines.append(r.drops.isEmpty ? "No drops." : "Drops: " + r.drops.map { d in
            let router = d.routerReachable.map { $0 ? "router answered" : "router silent too" } ?? "router not probed"
            return "\(d.start) for \(d.duration.map { String(format: "%.0f s", $0) } ?? "ongoing"), \(router)"
        }.joined(separator: "; "))
        if let paused = r.paused { lines.append(paused) }
        return lines.joined(separator: "\n")
    }

    static func speed(_ result: Reading<SpeedTestResult>, link: LinkDetails) -> String {
        guard let r = result.value else { return "\(dash) \(result.reason ?? "")" }
        func mbps(_ v: Double?) -> String { v.map { String(format: "%.1f Mbit/s", $0 / 1e6) } ?? dash }
        var lines = [
            "Download        \(mbps(r.downloadBitsPerSecond))",
            "Upload          \(mbps(r.uploadBitsPerSecond))",
            "Responsiveness  \(r.responsivenessRPM.map { String(format: "%.0f RPM", $0) } ?? dash)",
            "Idle latency    \(r.baseRTTMilliseconds.map { String(format: "%.1f ms", $0) } ?? dash)",
            "Interface       \(r.interface ?? dash)   server \(r.endpoint ?? dash)",
            "Link rate       \(link.primaryLinkRate.value.map { "\(Format.trimmed(Double($0) / 1e6)) Mbit/s on \(link.primaryInterface ?? "?")" } ?? "\(dash) \(link.primaryLinkRate.reason ?? "")")",
        ]
        lines += r.caveats
        return lines.joined(separator: "\n")
    }
}
