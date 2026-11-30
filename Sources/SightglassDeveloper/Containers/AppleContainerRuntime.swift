import Foundation
import SightglassEngine
import Synchronization

/// Apple's `container` tool (github.com/apple/container, 1.7.1 described here), which runs each
/// Linux container in its own lightweight virtual machine. It has no Docker socket: everything goes
/// through its command line, which talks to the `com.apple.container.apiserver` launch agent over XPC.
///
/// Read with `container system status --format json` (is it running), `container ls -a --format json`
/// (containers) and `container stats --no-stream --format json` (statistics; the tool itself takes two
/// samples two seconds apart). When the binary is not installed nothing is run and the runtime does
/// not appear. Never starts the service.
public final class AppleContainerRuntime: Sendable {
    /// Where the installer puts the command (`/usr/local`, per the project's README).
    public static let defaultPath = "/usr/local/bin/container"

    public let executable: String
    private let runner: any CommandRunning
    private let timeout: Duration
    private struct Cached: Sendable { var stats: [String: AppleContainerStats]; var at: Date }
    private let cache = Mutex<Cached?>(nil)
    private let refreshing = Mutex(false)
    /// Statistics are re-read after this long; reading them takes the tool two seconds.
    public let statsMaxAge: TimeInterval

    /// A runtime read through `executable`, or nil when that file is not an executable (not installed).
    public init?(executable: String = AppleContainerRuntime.defaultPath, runner: any CommandRunning = SystemCommandRunner(),
                 timeout: Duration = .seconds(10), statsMaxAge: TimeInterval = 5,
                 isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }) {
        guard isExecutable(executable) else { return nil }
        self.executable = executable; self.runner = runner; self.timeout = timeout; self.statsMaxAge = statsMaxAge
    }

    /// The endpoint the rest of the module uses to name this runtime.
    public var endpoint: ContainerRuntimeEndpoint {
        ContainerRuntimeEndpoint(kind: .appleContainer, socketPath: executable, resolvedPath: executable)
    }

    private func run(_ args: [String]) throws -> CommandResult {
        let r = try runner.run(executable, args, environment: ["PATH": "/usr/bin:/bin:/usr/local/bin", "HOME": NSHomeDirectory()],
                               directory: nil, timeout: timeout)
        if r.timedOut { throw CommandError("container \(args.first ?? "") took longer than \(timeout)") }
        return r
    }

    /// One reading: the service's state, every container, and statistics for the running ones
    /// (from the cache while it is fresh). Never throws: a failure becomes `error`.
    public func sample(now: Date = Date()) -> RuntimeState {
        var state = RuntimeState(endpoint: endpoint, name: endpoint.kind.displayName, containers: [])
        do {
            let status = try run(["system", "status", "--format", "json"])
            let parsed = AppleContainerJSON.status(status.stdout)
            state.version = parsed.version
            state.machineCPUs = parsed.cpus
            guard status.status == 0, parsed.running else {
                state.error = "Apple container is \(parsed.state ?? "not running")"
                return state
            }
            let list = try run(["ls", "--all", "--format", "json"])
            guard list.status == 0 else { throw CommandError(String(decoding: list.stderr, as: UTF8.self)) }
            let containers = try AppleContainerJSON.containers(list.stdout)
            let stats = containers.contains { $0.state == "running" } ? statistics(now: now) : [:]
            state.containers = containers.map { $0.info(stats: stats[$0.id]) }
        } catch {
            state.error = "\(error)"
        }
        return state
    }

    /// The last statistics read. When they are older than `statsMaxAge` a fresh read starts on a
    /// background thread (the tool takes two seconds) and the previous figures are returned meanwhile.
    private func statistics(now: Date) -> [String: AppleContainerStats] {
        let cached = cache.withLock { $0 }
        if cached.map({ now.timeIntervalSince($0.at) >= statsMaxAge }) ?? true {
            let start = refreshing.withLock { busy -> Bool in
                guard !busy else { return false }
                busy = true
                return true
            }
            if start {
                let thread = Thread { [self] in
                    defer { refreshing.withLock { $0 = false } }
                    readStatistics()
                }
                thread.qualityOfService = .utility
                thread.start()
            }
        }
        return cached?.stats ?? [:]
    }

    /// Reads statistics now, on the calling thread, and caches them.
    @discardableResult
    func readStatistics() -> [String: AppleContainerStats] {
        guard let r = try? run(["stats", "--no-stream", "--format", "json"]), r.status == 0,
              let parsed = try? AppleContainerJSON.stats(r.stdout) else { return [:] }
        let byID = Dictionary(parsed.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        cache.withLock { $0 = Cached(stats: byID, at: Date()) }
        return byID
    }

    /// `container start <id>`. Changes the container: the caller confirms where needed.
    public func start(_ id: String) throws { try action(["start", id]) }
    /// `container stop <id>`. Changes the container: confirm with the user first.
    public func stop(_ id: String) throws { try action(["stop", id]) }
    /// Stop then start: the tool has no restart command.
    public func restart(_ id: String) throws { try stop(id); try start(id) }

    /// The arguments each action runs, for tests and for the confirmation text.
    public static func arguments(start id: String) -> [String] { ["start", id] }
    /// The arguments `stop` runs.
    public static func arguments(stop id: String) -> [String] { ["stop", id] }

    private func action(_ args: [String]) throws {
        let r = try run(args)
        guard r.status == 0 else { throw CommandError(String(decoding: r.stderr, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)) }
    }

    /// The last `tail` lines a container wrote (`container logs -n`).
    public func logTail(_ id: String, tail: Int = 200) throws -> [String] {
        let r = try run(["logs", "-n", String(max(1, min(tail, 1000))), id])
        guard r.status == 0 else { throw CommandError(String(decoding: r.stderr, as: UTF8.self)) }
        return ContainerLogs.lines(from: r.stdout, maxLines: tail)
    }
}

/// One container from `container ls --format json`, in either the current shape
/// (`configuration` + `status.state`) or the older one (top-level `status` string).
struct AppleContainer: Equatable {
    var id: String
    var state: String
    var image: String?
    var ports: [PublishedPort]
    var labels: [String: String]
    var cpus: Int?
    var memoryBytes: UInt64?
    var startedAt: Date?
    var created: Date?

    func info(stats: AppleContainerStats?) -> ContainerInfo {
        let running = state == "running"
        var figures: ContainerFigures?
        if running, let s = stats {
            let limit: Reading<UInt64> = (s.memoryLimitBytes ?? memoryBytes).map { .measured($0) } ?? .unavailable(String(localized: "The tool did not report a memory limit", bundle: .sightglass))
            let used: Reading<UInt64> = s.memoryUsageBytes.map { .measured($0) } ?? .unavailable(String(localized: "The tool did not report memory use", bundle: .sightglass))
            figures = ContainerFigures(
                // The tool's own figure over its two-second window: 1.0 is one CPU of the container's VM.
                cpuPercent: s.cpuUtilization.map { .measured($0 * 100) } ?? .unavailable(String(localized: "The tool did not report CPU use", bundle: .sightglass)),
                memoryUsedBytes: used, memoryLimitBytes: limit,
                memoryPercent: used.combined(with: limit) { Double($0) / Double(max($1, 1)) * 100 },
                networkReceivedBytes: s.networkRxBytes.map { .measured($0) } ?? .unavailable(String(localized: "Not reported", bundle: .sightglass)),
                networkSentBytes: s.networkTxBytes.map { .measured($0) } ?? .unavailable(String(localized: "Not reported", bundle: .sightglass)),
                blockReadBytes: s.blockReadBytes.map { .measured($0) } ?? .unavailable(String(localized: "Not reported", bundle: .sightglass)),
                blockWrittenBytes: s.blockWriteBytes.map { .measured($0) } ?? .unavailable(String(localized: "Not reported", bundle: .sightglass)),
                pids: s.numProcesses.map { .measured($0) } ?? .unavailable(String(localized: "Not reported", bundle: .sightglass)),
                readAt: nil, windowSeconds: 2)
        }
        return ContainerInfo(id: id, name: id, image: image, state: running ? "running" : state == "stopping" ? "running" : "exited",
                             statusText: state, createdAt: created, compose: nil, ports: ports, bindSources: [], health: nil,
                             restartCount: .unavailable(String(localized: "Apple container does not report restarts", bundle: .sightglass)), oomKilled: nil, exitCode: nil,
                             limits: ContainerLimits(memoryBytes: memoryBytes, cpus: cpus.map(Double.init), cpuset: nil, pids: nil, restartPolicy: nil),
                             figures: figures,
                             figuresUnavailableReason: running ? (stats == nil ? "Statistics not read yet" : nil) : "Not running",
                             worktree: nil)
    }
}

/// One row of `container stats --format json`. Every field but `id` may be missing.
struct AppleContainerStats: Decodable, Equatable {
    var id: String
    var memoryUsageBytes: UInt64?
    var memoryLimitBytes: UInt64?
    var cpuUsageUsec: UInt64?
    var networkRxBytes: UInt64?
    var networkTxBytes: UInt64?
    var blockReadBytes: UInt64?
    var blockWriteBytes: UInt64?
    var numProcesses: UInt64?
    /// Fraction of one core over the tool's window (2.5 = two and a half cores).
    var cpuUtilization: Double?
}

enum AppleContainerJSON {
    struct Status { var running: Bool; var state: String?; var version: String?; var cpus: Int? }

    /// `container system status --format json`: `{"status":"running", "server": {"version": …}, "host": {"cpus": …}}`.
    static func status(_ data: Data) -> Status {
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return Status(running: false, state: nil) }
        let state = o["status"] as? String
        let server = o["server"] as? [String: Any]
        return Status(running: state == "running", state: state, version: server?["version"] as? String,
                      cpus: (o["host"] as? [String: Any])?["cpus"] as? Int)
    }

    static func containers(_ data: Data) throws -> [AppleContainer] {
        guard let rows = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw CommandError("container ls did not print a JSON array")
        }
        return rows.compactMap { row in
            let config = row["configuration"] as? [String: Any] ?? [:]
            guard let id = (row["id"] as? String) ?? (config["id"] as? String) else { return nil }
            let statusObject = row["status"] as? [String: Any]
            let state = (statusObject?["state"] as? String) ?? (row["status"] as? String) ?? "unknown"
            let image = (config["image"] as? [String: Any])?["reference"] as? String
            let resources = config["resources"] as? [String: Any]
            var ports: [PublishedPort] = []
            for p in config["publishedPorts"] as? [[String: Any]] ?? [] {
                guard let host = (p["hostPort"] as? NSNumber)?.intValue, let container = (p["containerPort"] as? NSNumber)?.intValue else { continue }
                let count = max(1, (p["count"] as? NSNumber)?.intValue ?? 1)
                let address = (p["hostAddress"] as? String) ?? ((p["hostAddress"] as? [String: Any]).flatMap { $0.values.first as? String })
                for i in 0..<count where host + i <= 65_535 && container + i <= 65_535 {
                    ports.append(PublishedPort(hostIP: address, hostPort: UInt16(host + i), containerPort: UInt16(container + i),
                                               proto: (p["proto"] as? String) ?? "tcp"))
                }
            }
            let iso = ISO8601DateFormatter()
            return AppleContainer(id: id, state: state, image: image, ports: ports, labels: config["labels"] as? [String: String] ?? [:],
                                  cpus: (resources?["cpus"] as? NSNumber)?.intValue,
                                  memoryBytes: (resources?["memoryInBytes"] as? NSNumber)?.uint64Value,
                                  startedAt: (statusObject?["startedDate"] as? String).flatMap(iso.date(from:)),
                                  created: (config["creationDate"] as? String).flatMap(iso.date(from:)))
        }
    }

    static func stats(_ data: Data) throws -> [AppleContainerStats] {
        try JSONDecoder().decode([AppleContainerStats].self, from: data)
    }
}
