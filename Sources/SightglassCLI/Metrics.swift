import Foundation
import Network
import SightglassEngine

/// The Prometheus text format (PRD 7.9) of a snapshot. Pure, so the exact output is tested.
///
/// An unavailable reading is left out, never written as 0, so a scrape never records a zero that
/// was not measured. Estimated readings carry `estimated="true"`. Owners are labelled by kind and
/// name; label values are escaped as the format requires.
public enum PrometheusText {
    public static func render(_ s: Snapshot) -> String {
        var out = MetricsWriter()
        out.gauge("sightglass_cpu_usage_ratio", "Share of all CPU cores busy, 0 to 1", s.cpu.total)
        out.gauge("sightglass_cpu_user_ratio", "Share of all CPU cores in user code", s.cpu.user)
        out.gauge("sightglass_cpu_system_ratio", "Share of all CPU cores in the kernel", s.cpu.system)
        if s.cpu.loadAverage.count == 3 {
            out.family("sightglass_load_average", "Load average over 1, 5 and 15 minutes")
            for (period, value) in zip(["1m", "5m", "15m"], s.cpu.loadAverage) { out.sample("sightglass_load_average", ["period": period], value) }
        }
        out.gauge("sightglass_memory_total_bytes", "Physical memory", .measured(Double(s.memory.totalBytes)))
        out.gauge("sightglass_memory_used_bytes", "Memory in use, as Activity Monitor counts it", s.memory.usedBytes.map { Double($0) })
        out.gauge("sightglass_memory_compressed_bytes", "Memory held by the compressor", s.memory.compressedBytes.map { Double($0) })
        out.gauge("sightglass_swap_used_bytes", "Swap in use", s.memory.swapUsedBytes.map { Double($0) })
        if let pressure = s.memory.pressure.value {
            out.family("sightglass_memory_pressure", "1 for the current memory pressure level")
            out.sample("sightglass_memory_pressure", ["level": pressure.rawValue], 1)
        }
        out.gauge("sightglass_network_receive_bytes_per_second", "Bytes received per second on the primary interfaces", s.network.downBytesPerSecond)
        out.gauge("sightglass_network_transmit_bytes_per_second", "Bytes sent per second on the primary interfaces", s.network.upBytesPerSecond)
        out.gauge("sightglass_disk_read_bytes_per_second", "Bytes read from disk per second", s.disk.readBytesPerSecond)
        out.gauge("sightglass_disk_write_bytes_per_second", "Bytes written to disk per second", s.disk.writeBytesPerSecond)
        out.gauge("sightglass_gpu_usage_ratio", "GPU device utilisation, 0 to 1", s.gpu.utilization)
        out.gauge("sightglass_gpu_power_watts", "GPU power from its energy counter", s.gpu.powerWatts)
        out.gauge("sightglass_system_power_watts", "Whole-machine power", s.battery.systemPowerWatts)
        if s.battery.isPresent { out.gauge("sightglass_battery_charge_ratio", "Battery charge, 0 to 1", s.battery.chargeFraction) }
        out.gauge("sightglass_cpu_temperature_celsius", "Mean CPU core temperature", s.thermal.cpuTemperatureCelsius)
        out.gauge("sightglass_self_cpu_cores", "The monitor's own CPU use, in cores", s.selfCost.cpu)

        if let owners = s.attribution?.owners, !owners.isEmpty {
            let shown = Array(owners.prefix(50))
            let labelled = Array(zip(shown, labels(shown)))
            out.family("sightglass_owner_cpu_cores", "CPU use per owner (app, agent, runtime), in cores")
            for (o, l) in labelled { out.sample("sightglass_owner_cpu_cores", l, o.cpu) }
            out.family("sightglass_owner_memory_bytes", "Memory per owner")
            for (o, l) in labelled { out.sample("sightglass_owner_memory_bytes", l, Double(o.memoryBytes)) }
            out.family("sightglass_owner_energy_watts", "CPU energy per owner")
            for (o, l) in labelled { out.sample("sightglass_owner_energy_watts", l, o.energyWatts) }
        }
        return out.text
    }

    static func labels(_ o: OwnerUsage) -> [String: String] { ["kind": o.owner.id.kind.rawValue, "owner": o.owner.name] }

    /// The labels of each owner, in order. Two owners can share a kind and a name (two binaries
    /// called python3 at different paths); those also carry their `key`, because a scrape must
    /// not hold two samples of one family with the same labels.
    static func labels(_ owners: [OwnerUsage]) -> [[String: String]] {
        let plain = owners.map { labels($0) }
        var count: [[String: String]: Int] = [:]
        for l in plain { count[l, default: 0] += 1 }
        return zip(owners, plain).map { o, l in
            guard count[l, default: 0] > 1 else { return l }
            var distinct = l
            distinct["key"] = TopText.shortenHome(o.owner.id.key)
            return distinct
        }
    }

    /// Escapes a label value: backslash, double quote and newline.
    static func escape(_ value: String) -> String {
        value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"").replacingOccurrences(of: "\n", with: "\\n")
    }

    static func number(_ value: Double) -> String {
        if value == value.rounded(), abs(value) < 1e15 { return String(Int64(value)) }
        return String(value)
    }
}

/// Builds the exposition text: HELP and TYPE once per family, then its samples.
struct MetricsWriter {
    var text = ""

    mutating func family(_ name: String, _ help: String) {
        text += "# HELP \(name) \(help)\n# TYPE \(name) gauge\n"
    }

    mutating func gauge(_ name: String, _ help: String, _ reading: Reading<Double>) {
        guard reading.value != nil else { return }
        family(name, help)
        sample(name, [:], reading)
    }

    mutating func sample(_ name: String, _ labels: [String: String], _ reading: Reading<Double>) {
        guard let value = reading.value, value.isFinite else { return }
        var labels = labels
        if reading.isEstimated { labels["estimated"] = "true" }
        sample(name, labels, value)
    }

    mutating func sample(_ name: String, _ labels: [String: String], _ value: Double) {
        guard value.isFinite else { return }
        let body = labels.isEmpty ? "" : "{" + labels.sorted { $0.key < $1.key }
            .map { "\($0.key)=\"\(PrometheusText.escape($0.value))\"" }.joined(separator: ",") + "}"
        text += "\(name)\(body) \(PrometheusText.number(value))\n"
    }
}

/// A Prometheus endpoint on the loopback interface only. Answers `GET /metrics`; everything else
/// is 404. Started only by `sightglass serve --metrics --port <n>`: nothing listens otherwise.
public final class MetricsServer: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "sightglass.metrics")
    private let body: @Sendable () async -> String

    /// Binds 127.0.0.1:`port` (0 picks a free port, for tests).
    public init(port: UInt16, body: @escaping @Sendable () async -> String) throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: port) ?? .any)
        parameters.acceptLocalOnly = true
        listener = try NWListener(using: parameters)
        self.body = body
    }

    /// Starts listening; returns the bound port once ready.
    public func start() async throws -> UInt16 {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<UInt16, Error>) in
            let once = OnceFlag()
            listener.stateUpdateHandler = { [listener] state in
                switch state {
                case .ready: if once.take() { continuation.resume(returning: listener.port?.rawValue ?? 0) }
                case .failed(let error): if once.take() { continuation.resume(throwing: error) }
                default: break
                }
            }
            // Not through self: a connection is answered for as long as the listener listens, whoever
            // still holds the server.
            listener.newConnectionHandler = { [queue, body] connection in
                connection.start(queue: queue)
                MetricsServer.receive(connection, Data(), body: body)
            }
            listener.start(queue: queue)
        }
    }

    public func stop() { listener.cancel() }

    /// Whether a request line asks for the metrics: `GET /metrics`, with or without a query string
    /// (a scraper may add parameters; they are ignored).
    static func asksForMetrics(_ line: String) -> Bool {
        line.hasPrefix("GET /metrics ") || line.hasPrefix("GET /metrics?") || line == "GET /metrics"
    }

    /// Reads until the request line is whole, then answers: a client may send the line in more
    /// than one segment, and half of it is not another path. Stops at 8 KB or when the client does.
    private static func receive(_ connection: NWConnection, _ earlier: Data, body: @escaping @Sendable () async -> String) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8_192) { data, _, isComplete, error in
            var received = earlier
            if let data { received.append(data) }
            if !received.contains(UInt8(10)), !isComplete, error == nil, data != nil, received.count < 8_192 {
                MetricsServer.receive(connection, received, body: body)
                return
            }
            let request = String(decoding: received, as: UTF8.self)
            let line = request.split(separator: "\r\n", maxSplits: 1).first.map(String.init) ?? ""
            Task {
                let response: String
                if MetricsServer.asksForMetrics(line) {
                    let text = await body()
                    response = "HTTP/1.1 200 OK\r\nContent-Type: text/plain; version=0.0.4; charset=utf-8\r\nContent-Length: \(text.utf8.count)\r\nConnection: close\r\n\r\n" + text
                } else {
                    let text = "Not found: only GET /metrics is served\n"
                    response = "HTTP/1.1 404 Not Found\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Length: \(text.utf8.count)\r\nConnection: close\r\n\r\n" + text
                }
                connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
            }
        }
    }
}

/// True for the first caller only.
final class OnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func take() -> Bool { lock.withLock { defer { done = true }; return !done } }
}

/// `sightglass serve --metrics --port <n>`.
public enum MetricsCLI {
    public static let command = "serve"

    static let usage = """
        Usage: sightglass serve --metrics --port <n> [--interval <s>]

        Serves the current figures in the Prometheus text format at http://127.0.0.1:<n>/metrics,
        on the loopback interface only, until stopped (Ctrl-C). Nothing listens unless this runs.
        Readings that are unavailable are left out, never written as 0.

          --metrics        Required: the only thing serve offers
          --port <n>       Required: the port, 1024 to 65535
          --interval <s>   Seconds between samples (1 to 60, default 5)
        """

    struct Options: Equatable {
        var port: UInt16
        var interval: Double = 5
    }

    static func parse(_ argv: [String]) throws -> Options? {
        if argv.contains("-h") || argv.contains("--help") { return nil }
        var metrics = false, port: UInt16?, interval = 5.0
        var i = 0
        while i < argv.count {
            switch argv[i] {
            case "--metrics": metrics = true
            case "--port":
                i += 1
                guard i < argv.count, let n = UInt16(argv[i]), n >= 1024 else { throw UsageError("--port needs a number from 1024 to 65535") }
                port = n
            case "--interval":
                i += 1
                guard i < argv.count, let s = Double(argv[i]), s >= 1, s <= 60 else { throw UsageError("--interval must be between 1 and 60 seconds") }
                interval = s
            default: throw UsageError("Unknown option \(argv[i])")
            }
            i += 1
        }
        guard metrics else { throw UsageError("serve needs --metrics: it is the only thing it serves") }
        guard let port else { throw UsageError("serve needs --port <n>: choose the port") }
        return Options(port: port, interval: interval)
    }

    public static func run(_ argv: [String]) async -> Int32 {
        let options: Options
        do {
            guard let parsed = try parse(argv) else { print(usage); return 0 }
            options = parsed
        } catch {
            FileHandle.standardError.write(Data(CLIUsage.error("\(error)", command: command).utf8))
            return 64
        }
        let latest = LatestSnapshot()
        let plan = SamplingPlan(intervals: Dictionary(uniqueKeysWithValues: Feed.allCases.map { ($0, options.interval) }))
        let sampler = Sampler(sources: EngineSources.system(), plan: plan)
        // Declared out here so it lives for the whole run, not only until it has started.
        let server: MetricsServer
        do {
            server = try MetricsServer(port: options.port) { await latest.text() }
            let port = try await server.start()
            print("Serving http://127.0.0.1:\(port)/metrics (loopback only). Ctrl-C stops.")
        } catch {
            FileHandle.standardError.write(Data("sightglass: could not listen on 127.0.0.1:\(options.port): \(error)\n".utf8))
            return 1
        }
        while true {
            await latest.set(await sampler.sampleOnce(.all))
            try? await Task.sleep(for: .seconds(options.interval))
            // A use in the loop: the listener the server owns lives as long as the loop runs.
            withExtendedLifetime(server) {}
        }
    }
}

actor LatestSnapshot {
    private var snapshot: Snapshot?
    func set(_ s: Snapshot) { snapshot = s }
    func text() -> String { snapshot.map(PrometheusText.render) ?? "" }
}
