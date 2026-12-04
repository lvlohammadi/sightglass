import Foundation
import SightglassEngine

/// The `sightglass net …` commands.
public enum NetworkCLI {
    /// Help text.
    public static let usage = """
    Usage: sightglass net [apps|sites|connections|quality|speedtest|verify] [options]

      net               Link, tunnel, rate per interface, top apps and the unattributed remainder
      net apps          By app, with each app's sites
      net sites         By site, with the apps that used it
      net connections   One row per connection (flow)
      net quality       Latency, jitter and loss to the router and a target you name; DNS lookup time
      net speedtest     Runs the system's networkQuality test now (about 15 s; loads the connection)
      net verify        Checks the module against netstat, nettop, ping and the system configuration

    Options:
      --json                 Machine-readable output
      --interval <s>         Seconds between the two samples a rate needs (default 2)
      --count <n>            Rows to show (default 15)
      --scope <s>            external (default), physical, tunnel, loopback, all, or an interface name
      --group-domains        net sites: group host names by registrable domain (marked ≈)
      --target <host>        net quality: public target (address or name); none unless given
      --rounds <n>           net quality: probe rounds (default 10); net verify: windows (default 30)
      --every <s>            net quality: seconds between rounds (default 1; the app uses 5)
      --dns <host>           net quality: host name whose lookup is timed
      --no-router            net quality: do not probe the router
      --interface <name>     net speedtest: bind the test to one interface

    Bytes are payload bytes per flow, exact integers in --json. Interface counters include headers;
    the difference is shown as the unattributed remainder, never hidden.
    """

    static let subcommands = ["apps", "sites", "connections", "quality", "speedtest", "verify"]

    /// `net --help` is the family's help; `net <sub> --help` is that subcommand's own.
    static func help(for argv: [String]) -> String {
        guard let sub = argv.first(where: subcommands.contains) else { return usage }
        return CLIUsage.subcommandHelp(usage, command: "net \(sub)", siblings: subcommands)
    }

    struct Options {
        var command = "overview"
        var json = false
        var interval = 2.0
        var count = 15
        var scope: InterfaceScope = .external
        var grouping: SiteGrouping = .fullName
        var target: String?
        var rounds: Int?
        var every = 1.0
        var dns: String?
        var probeRouter = true
        var interface: String?
    }

    struct UsageFailure: Error { var message: String }

    static func parse(_ argv: [String]) throws -> Options {
        var o = Options()
        var i = 0
        var sawCommand = false
        func value(_ flag: String) throws -> String {
            i += 1
            guard i < argv.count else { throw UsageFailure(message: "\(flag) needs a value") }
            return argv[i]
        }
        while i < argv.count {
            let a = argv[i]
            switch a {
            case "-h", "--help", "help": o.command = "help"; return o
            case "--json": o.json = true
            case "--group-domains": o.grouping = .registrableDomain
            case "--no-router": o.probeRouter = false
            case "--interval":
                let t = try value(a)
                guard let s = Double(t), s >= 0.2, s <= 60 else { throw UsageFailure(message: "--interval must be 0.2 to 60 seconds") }
                o.interval = s
            case "--count":
                let t = try value(a)
                guard let n = Int(t), n >= 1, n <= 1000 else { throw UsageFailure(message: "--count must be 1 to 1000") }
                o.count = n
            case "--rounds":
                let t = try value(a)
                guard let n = Int(t), n >= 1, n <= 10_000 else { throw UsageFailure(message: "--rounds must be 1 to 10000") }
                o.rounds = n
            case "--every":
                let t = try value(a)
                guard let s = Double(t), s >= 0.2, s <= 600 else { throw UsageFailure(message: "--every must be 0.2 to 600 seconds") }
                o.every = s
            case "--scope":
                let t = try value(a)
                switch t {
                case "external": o.scope = .external
                case "physical": o.scope = .physical
                case "tunnel": o.scope = .tunnel
                case "loopback": o.scope = .loopback
                case "all": o.scope = .all
                default:
                    // Anything else must be an interface of this Mac.
                    guard if_nametoindex(t) != 0 else {
                        throw UsageFailure(message: "--scope must be external, physical, tunnel, loopback, all or an interface name (en0…), got \"\(t)\"")
                    }
                    o.scope = .interface(t)
                }
            case "--target": o.target = try value(a)
            case "--dns": o.dns = try value(a)
            case "--interface":
                let t = try value(a)
                // Like --scope: it must be an interface of this Mac, or the test fails after its start.
                guard if_nametoindex(t) != 0 else {
                    throw UsageFailure(message: "--interface must be an interface name (en0…), got \"\(t)\"")
                }
                o.interface = t
            default:
                if a.hasPrefix("-") { throw UsageFailure(message: "Unknown option \(a)") }
                guard !sawCommand, subcommands.contains(a) else {
                    throw UsageFailure(message: "Unknown net command \"\(a)\"")
                }
                o.command = a
                sawCommand = true
            }
            i += 1
        }
        // Checked here, with the other bad values, so it exits 64 with one line like them.
        if o.command == "quality", !o.probeRouter, o.target == nil, o.dns == nil {
            throw UsageFailure(message: "Nothing to probe: give --target or --dns, or drop --no-router")
        }
        return o
    }

    /// Runs `sightglass net <argv>`; returns the exit status.
    public static func run(_ argv: [String]) async -> Int32 {
        // Hidden: the receiving end of `net verify`'s known transfer.
        if argv == ["_receive"] { return LoopbackTransfer.receive() }
        if argv.first == "help" || argv.contains("-h") || argv.contains("--help") { print(help(for: argv)); return 0 }
        let options: Options
        do { options = try parse(argv) } catch let failure as UsageFailure {
            FileHandle.standardError.write(Data(CLIUsage.error(failure.message, command: "net").utf8))
            return 64
        } catch { return 64 }
        do {
            switch options.command {
            case "help": print(usage)
            case "quality": try await quality(options)
            case "speedtest": try speedtest(options)
            case "verify": try await NetworkVerify.run(windows: options.rounds ?? 30, interval: options.interval, json: options.json, target: options.target)
            default: try await traffic(options)
            }
            return 0
        } catch {
            FileHandle.standardError.write(Data("sightglass net: \(error)\n".utf8))
            return 1
        }
    }

    static func printJSON<T: Encodable>(_ value: T) throws {
        let encoder = JSONOutput.encoder()
        print(String(decoding: try encoder.encode(value), as: UTF8.self))
    }

    // MARK: Traffic views

    struct Overview: Encodable {
        var link: LinkDetails
        var tunnel: Reading<TunnelState>
        var sample: NetworkSample
    }

    /// Two samples, with site roles filled in from the link and the tunnel.
    static func sampleTwice(_ o: Options) async -> (NetworkSample, LinkDetails, Reading<TunnelState>) {
        let link = LinkReader.read()
        let tunnel = TunnelDetector.detect(TunnelDetector.currentInputs())
        let monitor = NetworkMonitor(roles: LinkReader.roles(link: link, tunnel: tunnel.value),
                                     mediumInterfaces: LinkReader.mediumInterfaces(link))
        _ = await monitor.sample(scope: o.scope, grouping: o.grouping)
        if let state = tunnel.value, let owner = state.owner {
            let server = await monitor.busiestRemote(of: owner.pid, excludingInterface: state.interface)
            await monitor.updateRoles(LinkReader.roles(link: link, tunnel: state, tunnelServerAddresses: Set([server].compactMap { $0 })))
        }
        try? await Task.sleep(for: .seconds(o.interval))
        let sample = await monitor.sample(scope: o.scope, grouping: o.grouping)
        return (sample, link, tunnel)
    }

    static func traffic(_ o: Options) async throws {
        let (sample, link, tunnel) = await sampleTwice(o)
        switch o.command {
        case "apps":
            if o.json { return try printJSON(sample.apps.map { Array($0.prefix(o.count)) }) }
            print(NetworkText.apps(sample, count: o.count))
        case "sites":
            if o.json { return try printJSON(sample.sites.map { Array($0.prefix(o.count)) }) }
            print(NetworkText.sites(sample, count: o.count))
        case "connections":
            if o.json { return try printJSON(sample.connections.map { Array($0.prefix(o.count)) }) }
            print(NetworkText.connections(sample, count: o.count))
        default:
            if o.json { return try printJSON(Overview(link: link, tunnel: tunnel, sample: sample)) }
            print(NetworkText.overview(sample, link: link, tunnel: tunnel, count: o.count))
        }
    }

    // MARK: Quality

    struct QualityOutput: Encodable {
        var report: QualityReport
        var rounds: [QualityRound]
    }

    static func quality(_ o: Options) async throws {
        let settings = QualitySettings(probeRouter: o.probeRouter, publicTarget: o.target, dnsTestHost: o.dns,
                                       interval: o.every, pauseInLowPowerMode: false)
        let monitor = QualityMonitor(settings: settings)
        var rounds: [QualityRound] = []
        let total = o.rounds ?? 10
        for n in 0..<total {
            if let round = await monitor.runRound() { rounds.append(round) }
            if n + 1 < total { try await Task.sleep(for: .seconds(o.every)) }
        }
        let report = await monitor.report()
        if o.json { return try printJSON(QualityOutput(report: report, rounds: rounds)) }
        print(NetworkText.quality(report))
    }

    // MARK: Speed

    struct SpeedOutput: Encodable {
        var result: Reading<SpeedTestResult>
        var linkRate: Reading<UInt64>
        var primaryInterface: String?
        var caveats: [String]
    }

    static func speedtest(_ o: Options) throws {
        if !o.json { print("Running networkQuality (about 15 seconds; this loads the connection)…") }
        let link = LinkReader.read()
        let result = SpeedTestRunner(interface: o.interface).run()
        let output = SpeedOutput(result: result, linkRate: link.primaryLinkRate, primaryInterface: link.primaryInterface,
                                 caveats: result.value?.caveats ?? [])
        if o.json { return try printJSON(output) }
        print(NetworkText.speed(result, link: link))
    }
}

extension NetworkCLI.UsageFailure: CustomStringConvertible {
    var description: String { message }
}
