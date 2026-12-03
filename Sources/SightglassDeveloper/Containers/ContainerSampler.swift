import Foundation
import SightglassEngine
import Synchronization

/// A port a container publishes on the Mac.
public struct PublishedPort: Sendable, Codable, Equatable, Hashable {
    /// Host address it is bound to: "0.0.0.0" or "::" for every interface.
    public var hostIP: String?
    /// Port on the Mac.
    public var hostPort: UInt16
    /// Port inside the container.
    public var containerPort: UInt16
    /// "tcp", "udp" or "sctp".
    public var proto: String

    /// A published port.
    public init(hostIP: String?, hostPort: UInt16, containerPort: UInt16, proto: String) {
        self.hostIP = hostIP; self.hostPort = hostPort; self.containerPort = containerPort; self.proto = proto
    }

    /// As `docker ps` prints it: `0.0.0.0:6390->6379/tcp`.
    public var dockerText: String {
        let ip = hostIP.map { $0.contains(":") ? "[\($0)]" : $0 } ?? "0.0.0.0"
        return "\(ip):\(hostPort)->\(containerPort)/\(proto)"
    }
}

/// The Compose project a container belongs to, from its `com.docker.compose.*` labels.
public struct ComposeInfo: Sendable, Codable, Equatable {
    /// Compose project name.
    public var project: String
    /// Compose service name.
    public var service: String?
    /// The folder `docker compose` was run from, as a path on the Mac.
    public var workingDirectory: String?
    /// Compose files the project was started with.
    public var configFiles: [String]

    /// A value with every field given.
    public init(project: String, service: String? = nil, workingDirectory: String? = nil, configFiles: [String]) {
        self.project = project
        self.service = service
        self.workingDirectory = workingDirectory
        self.configFiles = configFiles
    }
}

/// Limits set on a container. Nil fields mean no limit was set.
public struct ContainerLimits: Sendable, Codable, Equatable {
    /// Memory limit in bytes.
    public var memoryBytes: UInt64?
    /// CPUs, from `--cpus` or quota ÷ period.
    public var cpus: Double?
    /// CPUs the container may run on, such as `0-1`.
    public var cpuset: String?
    /// Process limit.
    public var pids: Int64?
    /// Restart policy, such as `unless-stopped`; nil for `no`.
    public var restartPolicy: String?

    /// A value with every field given.
    public init(memoryBytes: UInt64? = nil, cpus: Double? = nil, cpuset: String? = nil, pids: Int64? = nil, restartPolicy: String? = nil) {
        self.memoryBytes = memoryBytes
        self.cpus = cpus
        self.cpuset = cpuset
        self.pids = pids
        self.restartPolicy = restartPolicy
    }
}

/// Statistics computed from the runtime's counters, as `docker stats` computes them.
public struct ContainerFigures: Sendable, Codable, Equatable {
    /// Share of one virtual-machine CPU × 100, over `windowSeconds`.
    public var cpuPercent: Reading<Double>
    /// Memory in use without the inactive file cache.
    public var memoryUsedBytes: Reading<UInt64>
    /// The container's limit, or the virtual machine's memory when none is set.
    public var memoryLimitBytes: Reading<UInt64>
    /// Used ÷ limit × 100.
    public var memoryPercent: Reading<Double>
    /// Bytes received since the container started, all interfaces.
    public var networkReceivedBytes: Reading<UInt64>
    /// Bytes sent since the container started, all interfaces.
    public var networkSentBytes: Reading<UInt64>
    /// Bytes read from block devices since the container started.
    public var blockReadBytes: Reading<UInt64>
    /// Bytes written to block devices since the container started.
    public var blockWrittenBytes: Reading<UInt64>
    /// Processes in the container.
    public var pids: Reading<UInt64>
    /// The runtime's timestamp for the sample.
    public var readAt: String?
    /// Runtime time between the two CPU samples, when CPU was computed.
    public var windowSeconds: Double?

    /// A value with every field given.
    public init(cpuPercent: Reading<Double>, memoryUsedBytes: Reading<UInt64>, memoryLimitBytes: Reading<UInt64>, memoryPercent: Reading<Double>, networkReceivedBytes: Reading<UInt64>, networkSentBytes: Reading<UInt64>, blockReadBytes: Reading<UInt64>, blockWrittenBytes: Reading<UInt64>, pids: Reading<UInt64>, readAt: String? = nil, windowSeconds: Double? = nil) {
        self.cpuPercent = cpuPercent
        self.memoryUsedBytes = memoryUsedBytes
        self.memoryLimitBytes = memoryLimitBytes
        self.memoryPercent = memoryPercent
        self.networkReceivedBytes = networkReceivedBytes
        self.networkSentBytes = networkSentBytes
        self.blockReadBytes = blockReadBytes
        self.blockWrittenBytes = blockWrittenBytes
        self.pids = pids
        self.readAt = readAt
        self.windowSeconds = windowSeconds
    }
}

/// One container.
public struct ContainerInfo: Sendable, Codable, Equatable, Identifiable {
    /// Full container id.
    public var id: String
    /// Name without the leading slash.
    public var name: String
    /// Image reference.
    public var image: String?
    /// running, exited, paused, restarting, created, removing or dead.
    public var state: String
    /// The runtime's own summary, such as "Up 4 hours (healthy)".
    public var statusText: String?
    /// When the container was created.
    public var createdAt: Date?
    /// Compose project, from labels.
    public var compose: ComposeInfo?
    /// Ports published on the Mac.
    public var ports: [PublishedPort]
    /// Host folders bind-mounted into the container.
    public var bindSources: [String]
    /// healthy, unhealthy or starting; nil without a health check.
    public var health: String?
    /// How many times the runtime restarted it.
    public var restartCount: Reading<Int>
    /// True when the last exit was the kernel's out-of-memory killer.
    public var oomKilled: Bool?
    /// Exit code of the last run.
    public var exitCode: Int?
    /// Nil when the container could not be inspected.
    public var limits: ContainerLimits?
    /// Nil when the container is not running.
    public var figures: ContainerFigures?
    /// Why `figures` is nil.
    public var figuresUnavailableReason: String?
    /// The worktree the container was started from, filled in by the activity mapper.
    public var worktree: String?

    /// The first 12 characters of the id, as `docker ps` shows it.
    public var shortID: String { String(id.prefix(12)) }

    /// A value with every field given.
    public init(id: String, name: String, image: String? = nil, state: String, statusText: String? = nil, createdAt: Date? = nil, compose: ComposeInfo? = nil, ports: [PublishedPort], bindSources: [String], health: String? = nil, restartCount: Reading<Int>, oomKilled: Bool? = nil, exitCode: Int? = nil, limits: ContainerLimits? = nil, figures: ContainerFigures? = nil, figuresUnavailableReason: String? = nil, worktree: String? = nil) {
        self.id = id
        self.name = name
        self.image = image
        self.state = state
        self.statusText = statusText
        self.createdAt = createdAt
        self.compose = compose
        self.ports = ports
        self.bindSources = bindSources
        self.health = health
        self.restartCount = restartCount
        self.oomKilled = oomKilled
        self.exitCode = exitCode
        self.limits = limits
        self.figures = figures
        self.figuresUnavailableReason = figuresUnavailableReason
        self.worktree = worktree
    }
}

/// What a runtime's own processes cost on the Mac: its virtual machine and helpers.
public struct RuntimeHostCost: Sendable, Codable, Equatable {
    /// Share of one Mac core; 1.0 is one core fully busy.
    public var cpu: Reading<Double>
    /// Physical footprint of the runtime's processes.
    public var memoryBytes: UInt64
    /// Watts over the window, from per-process energy.
    public var energyWatts: Reading<Double>
    /// How many of the runtime's processes were summed.
    public var processCount: Int
    /// The engine owner whose processes were summed.
    public var owner: String

    /// A value with every field given.
    public init(cpu: Reading<Double>, memoryBytes: UInt64, energyWatts: Reading<Double>, processCount: Int, owner: String) {
        self.cpu = cpu
        self.memoryBytes = memoryBytes
        self.energyWatts = energyWatts
        self.processCount = processCount
        self.owner = owner
    }
}

/// One runtime and its containers.
public struct RuntimeState: Sendable, Codable, Equatable {
    /// The socket the runtime was read through.
    public var endpoint: ContainerRuntimeEndpoint
    /// Product name.
    public var name: String
    /// Engine version.
    public var version: String?
    /// Docker API version the runtime speaks.
    public var apiVersion: String?
    /// CPUs and memory of the runtime's virtual machine.
    public var machineCPUs: Int?
    /// Memory of the runtime's virtual machine, in bytes.
    public var machineMemoryBytes: Int64?
    /// Set when the runtime could not be read; containers are then empty.
    public var error: String?
    /// Every container, stopped ones included.
    public var containers: [ContainerInfo]
    /// Filled in from the process table by the caller.
    public var hostCost: RuntimeHostCost?

    /// A value with every field given.
    public init(endpoint: ContainerRuntimeEndpoint, name: String, version: String? = nil, apiVersion: String? = nil, machineCPUs: Int? = nil, machineMemoryBytes: Int64? = nil, error: String? = nil, containers: [ContainerInfo], hostCost: RuntimeHostCost? = nil) {
        self.endpoint = endpoint
        self.name = name
        self.version = version
        self.apiVersion = apiVersion
        self.machineCPUs = machineCPUs
        self.machineMemoryBytes = machineMemoryBytes
        self.error = error
        self.containers = containers
        self.hostCost = hostCost
    }
}

/// Reads containers and their statistics from one or more runtimes. Keeps the
/// previous CPU counters per container so each one-shot sample yields a CPU figure
/// over the time since the last one, and caches inspect results until a
/// container's state changes.
public final class ContainerSampler: Sendable {
    private struct Previous: Sendable { var cpu: DockerStats.CPUStats; var read: Date? }
    private struct Inspected: Sendable { var key: String; var at: Date; var value: DockerContainerInspect }
    private struct Meta: Sendable { var version: DockerVersion?; var info: DockerInfo?; var at: Date }
    private struct State: Sendable {
        var previous: [String: Previous] = [:]
        var inspected: [String: Inspected] = [:]
        var meta: [String: Meta] = [:]
        var seenByEndpoint: [String: Set<String>] = [:]
    }

    private let state = Mutex(State())
    /// Deadline for each request to the runtime.
    public let timeout: Duration
    /// Inspect results are re-read after this long even without a state change, for restart counts.
    public let inspectMaxAge: TimeInterval

    /// A sampler with a per-request `timeout`.
    public init(timeout: Duration = .seconds(3), inspectMaxAge: TimeInterval = 30) {
        self.timeout = timeout; self.inspectMaxAge = inspectMaxAge
    }

    /// Reads one runtime. Never throws: a runtime that cannot be read comes back with `error` set.
    public func sample(_ endpoint: ContainerRuntimeEndpoint, now: Date = Date()) -> RuntimeState {
        let client = DockerClient(socketPath: endpoint.socketPath, timeout: timeout)
        var runtime = RuntimeState(endpoint: endpoint, name: endpoint.kind.displayName, containers: [])

        let meta: Meta = state.withLock { $0.meta[endpoint.resolvedPath] }.flatMap { now.timeIntervalSince($0.at) < 300 ? $0 : nil }
            ?? {
                let m = Meta(version: try? client.version(), info: try? client.info(), at: now)
                if m.version != nil || m.info != nil {
                    state.withLock { $0.meta[endpoint.resolvedPath] = m }
                }
                return m
            }()
        runtime.version = meta.version?.version
        runtime.apiVersion = meta.version?.apiVersion
        runtime.machineCPUs = meta.info?.cpuCount
        runtime.machineMemoryBytes = meta.info?.memoryTotal
        if let platform = meta.version?.platform?.name, !platform.isEmpty, endpoint.kind == .other {
            runtime.name = platform
        }

        let summaries: [DockerContainerSummary]
        do {
            summaries = try client.containers(all: true)
        } catch {
            runtime.error = "\(error)"
            return runtime
        }

        var live = Set<String>()
        for summary in summaries {
            live.insert(summary.id)
            runtime.containers.append(read(summary, client: client, now: now))
        }
        state.withLock { s in
            let gone = (s.seenByEndpoint[endpoint.resolvedPath] ?? []).subtracting(live)
            for id in gone {
                s.previous[id] = nil
                s.inspected[id] = nil
            }
            s.seenByEndpoint[endpoint.resolvedPath] = live
        }
        return runtime
    }

    /// Forgets every previous sample, so the next CPU figure needs two samples again.
    public func reset() { state.withLock { $0 = State() } }

    private func read(_ s: DockerContainerSummary, client: DockerClient, now: Date) -> ContainerInfo {
        let labels = s.labels ?? [:]
        var info = ContainerInfo(
            id: s.id,
            name: (s.names?.first).map { $0.hasPrefix("/") ? String($0.dropFirst()) : $0 } ?? String(s.id.prefix(12)),
            image: s.image, state: s.state ?? "unknown", statusText: s.status,
            createdAt: s.created.map { Date(timeIntervalSince1970: TimeInterval($0)) },
            compose: Self.compose(labels), ports: Self.ports(s.ports),
            bindSources: (s.mounts ?? []).compactMap { $0.type == "bind" ? $0.source.map(Self.hostPath) : nil },
            health: nil, restartCount: .unavailable(String(localized: "Not inspected", bundle: .sightglass)), oomKilled: nil, exitCode: nil,
            limits: nil, figures: nil, figuresUnavailableReason: nil, worktree: nil)

        // Inspect: limits, health, restart count. Re-read when the summary changes or it is old.
        let key = "\(s.state ?? "")|\(s.status ?? "")"
        let cached = state.withLock { $0.inspected[s.id] }
        let inspect: DockerContainerInspect?
        if let cached, cached.key == key, now.timeIntervalSince(cached.at) < inspectMaxAge {
            inspect = cached.value
        } else if let fresh = try? client.inspect(s.id) {
            state.withLock { $0.inspected[s.id] = Inspected(key: key, at: now, value: fresh) }
            inspect = fresh
        } else {
            inspect = nil
        }
        if let inspect {
            // A stopped container keeps its last health status; it means nothing then.
            if inspect.state?.running == true {
                info.health = inspect.state?.health?.status.flatMap { $0 == "none" || $0.isEmpty ? nil : $0 }
            }
            info.restartCount = inspect.restartCount.map { .measured($0) } ?? .unavailable(String(localized: "The runtime did not report restarts", bundle: .sightglass))
            info.oomKilled = inspect.state?.oomKilled
            info.exitCode = inspect.state?.exitCode
            if let host = inspect.hostConfig {
                var cpus: Double?
                if let nano = host.nanoCpus, nano > 0 {
                    cpus = Double(nano) / 1e9
                } else if let quota = host.cpuQuota, let period = host.cpuPeriod, quota > 0, period > 0 {
                    cpus = Double(quota) / Double(period)
                }
                info.limits = ContainerLimits(
                    memoryBytes: host.memory.flatMap { $0 > 0 ? UInt64($0) : nil }, cpus: cpus,
                    cpuset: host.cpusetCpus.flatMap { $0.isEmpty ? nil : $0 },
                    pids: host.pidsLimit.flatMap { $0 > 0 ? $0 : nil },
                    restartPolicy: host.restartPolicy?.name.flatMap { $0.isEmpty || $0 == "no" ? nil : $0 })
            }
        }

        guard ["running", "paused", "restarting"].contains(info.state) else {
            info.figuresUnavailableReason = "Not running"
            state.withLock { _ = $0.previous.removeValue(forKey: s.id) }
            return info
        }
        let stats: DockerStats
        do {
            stats = try client.stats(s.id, oneShot: true)
        } catch {
            info.figuresUnavailableReason = "\(error)"
            return info
        }
        // A restarting container has no sample yet: every counter is empty and the time is zero.
        if stats.read?.hasPrefix("0001-") ?? false {
            info.figuresUnavailableReason = "The runtime has no sample for this container yet"
            return info
        }
        info.figures = figures(for: s.id, stats: stats)
        return info
    }

    /// Computes figures and remembers this sample's CPU counters for the next call.
    func figures(for id: String, stats: DockerStats) -> ContainerFigures {
        let readDate = stats.read.flatMap(Self.parseDate)
        let previous: Previous? = {
            // A full (not one-shot) sample carries the runtime's own previous counters.
            if let pre = stats.precpuStats, (pre.systemCPUUsage ?? 0) > 0 {
                return Previous(cpu: pre, read: stats.preread.flatMap(Self.parseDate))
            }
            return state.withLock { $0.previous[id] }
        }()
        let cpu = ContainerStatsCalculator.cpuPercent(previous: previous?.cpu, current: stats.cpuStats)
        if let current = stats.cpuStats, current.systemCPUUsage != nil {
            state.withLock { $0.previous[id] = Previous(cpu: current, read: readDate) }
        }
        let network = ContainerStatsCalculator.network(stats.networks)
        let block = ContainerStatsCalculator.blockIO(stats.blkioStats)
        var window: Double?
        if cpu.isAvailable, let a = previous?.read, let b = readDate { window = b.timeIntervalSince(a) }
        return ContainerFigures(
            cpuPercent: cpu,
            memoryUsedBytes: ContainerStatsCalculator.memoryUsed(stats.memoryStats),
            memoryLimitBytes: ContainerStatsCalculator.memoryLimit(stats.memoryStats),
            memoryPercent: ContainerStatsCalculator.memoryPercent(stats.memoryStats),
            networkReceivedBytes: network.received, networkSentBytes: network.sent,
            blockReadBytes: block.read, blockWrittenBytes: block.written,
            pids: stats.pidsStats?.current.map { .measured($0) } ?? .unavailable(String(localized: "The runtime did not report a process count", bundle: .sightglass)),
            readAt: stats.read, windowSeconds: window)
    }

    static func compose(_ labels: [String: String]) -> ComposeInfo? {
        guard let project = labels["com.docker.compose.project"] else { return nil }
        let files = labels["com.docker.compose.project.config_files"]?
            .split(separator: ",").map { hostPath(String($0)) } ?? []
        return ComposeInfo(project: project, service: labels["com.docker.compose.service"],
                           workingDirectory: labels["com.docker.compose.project.working_dir"].map(hostPath),
                           configFiles: files)
    }

    /// Published ports only, one per host binding, in `docker ps` order.
    static func ports(_ ports: [DockerContainerSummary.Port]?) -> [PublishedPort] {
        var seen = Set<PublishedPort>()
        var result: [PublishedPort] = []
        for p in ports ?? [] {
            guard let host = p.publicPort, let container = p.privatePort else { continue }
            let port = PublishedPort(hostIP: p.ip, hostPort: host, containerPort: container, proto: p.type ?? "tcp")
            if seen.insert(port).inserted { result.append(port) }
        }
        return result
    }

    /// Docker Desktop reports some host paths under `/host_mnt`; the Mac path is the rest.
    static func hostPath(_ path: String) -> String {
        path.hasPrefix("/host_mnt/") ? String(path.dropFirst("/host_mnt".count)) : path
    }

    /// RFC 3339 with up to nanoseconds. Microseconds are kept (the system formatter keeps only milliseconds).
    static func parseDate(_ text: String) -> Date? {
        guard text.count >= 20, !text.hasPrefix("0001-") else { return nil }
        var base = text
        var fraction = 0.0
        if let dot = text.firstIndex(of: ".") {
            let digits = text[text.index(after: dot)...].prefix(while: \.isNumber)
            fraction = Double("0." + digits.prefix(6)) ?? 0
            base = String(text[..<dot]) + String(text[text.index(dot, offsetBy: digits.count + 1)...])
        }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: base).map { $0.addingTimeInterval(fraction) }
    }

}
