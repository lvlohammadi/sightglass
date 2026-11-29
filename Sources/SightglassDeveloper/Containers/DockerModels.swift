import Foundation

// Wire types for the Docker Engine API, as served by Docker Desktop, OrbStack,
// Colima, Rancher Desktop (moby) and Podman's compatibility API. Every field is
// optional: runtimes leave different ones out, and a missing field must become
// "unavailable", never zero.

/// One row of `GET /containers/json?all=1`.
struct DockerContainerSummary: Decodable, Sendable, Equatable {
    /// A port mapping; `publicPort` is nil for an exposed port that is not published.
    struct Port: Decodable, Sendable, Equatable {
        var ip: String?
        var privatePort: UInt16?
        var publicPort: UInt16?
        var type: String?
        enum CodingKeys: String, CodingKey { case ip = "IP", privatePort = "PrivatePort", publicPort = "PublicPort", type = "Type" }
    }
    /// A mount; `source` is a host path for a bind mount.
    struct Mount: Decodable, Sendable, Equatable {
        var type: String?
        var source: String?
        var destination: String?
        enum CodingKeys: String, CodingKey { case type = "Type", source = "Source", destination = "Destination" }
    }

    var id: String
    var names: [String]?
    var image: String?
    var command: String?
    var created: Int64?
    /// running, exited, paused, restarting, created, removing or dead.
    var state: String?
    /// "Up 4 hours (healthy)", "Exited (0) 2 days ago".
    var status: String?
    var ports: [Port]?
    var labels: [String: String]?
    var mounts: [Mount]?

    enum CodingKeys: String, CodingKey {
        case id = "Id", names = "Names", image = "Image", command = "Command", created = "Created"
        case state = "State", status = "Status", ports = "Ports", labels = "Labels", mounts = "Mounts"
    }
}

/// The parts of `GET /containers/{id}/json` Sightglass reads.
struct DockerContainerInspect: Decodable, Sendable, Equatable {
    struct ContainerState: Decodable, Sendable, Equatable {
        struct Health: Decodable, Sendable, Equatable {
            var status: String?
            var failingStreak: Int?
            enum CodingKeys: String, CodingKey { case status = "Status", failingStreak = "FailingStreak" }
        }
        var status: String?
        var running: Bool?
        var paused: Bool?
        var restarting: Bool?
        var oomKilled: Bool?
        var exitCode: Int?
        var startedAt: String?
        var finishedAt: String?
        var health: Health?
        enum CodingKeys: String, CodingKey {
            case status = "Status", running = "Running", paused = "Paused", restarting = "Restarting"
            case oomKilled = "OOMKilled", exitCode = "ExitCode", startedAt = "StartedAt", finishedAt = "FinishedAt"
            case health = "Health"
        }
    }
    struct HostConfig: Decodable, Sendable, Equatable {
        struct RestartPolicy: Decodable, Sendable, Equatable {
            var name: String?
            var maximumRetryCount: Int?
            enum CodingKeys: String, CodingKey { case name = "Name", maximumRetryCount = "MaximumRetryCount" }
        }
        /// Memory limit in bytes; 0 means none.
        var memory: Int64?
        /// CPU limit in billionths of a CPU (`--cpus`); 0 means none.
        var nanoCpus: Int64?
        var cpuQuota: Int64?
        var cpuPeriod: Int64?
        var cpusetCpus: String?
        var pidsLimit: Int64?
        var restartPolicy: RestartPolicy?
        enum CodingKeys: String, CodingKey {
            case memory = "Memory", nanoCpus = "NanoCpus", cpuQuota = "CpuQuota", cpuPeriod = "CpuPeriod"
            case cpusetCpus = "CpusetCpus", pidsLimit = "PidsLimit", restartPolicy = "RestartPolicy"
        }
    }

    var id: String?
    var restartCount: Int?
    var state: ContainerState?
    var hostConfig: HostConfig?
    enum CodingKeys: String, CodingKey { case id = "Id", restartCount = "RestartCount", state = "State", hostConfig = "HostConfig" }
}

/// `GET /containers/{id}/stats?stream=false[&one-shot=true]`.
struct DockerStats: Decodable, Sendable, Equatable {
    struct CPUUsage: Decodable, Sendable, Equatable {
        /// CPU time the container used, in nanoseconds.
        var totalUsage: UInt64?
        /// Per-CPU time; cgroup v1 only.
        var perCPUUsage: [UInt64]?
        enum CodingKeys: String, CodingKey { case totalUsage = "total_usage", perCPUUsage = "percpu_usage" }
        init(totalUsage: UInt64?, perCPUUsage: [UInt64]? = nil) { self.totalUsage = totalUsage; self.perCPUUsage = perCPUUsage }
    }
    struct CPUStats: Decodable, Sendable, Equatable {
        var cpuUsage: CPUUsage?
        /// Host (for Docker Desktop: the virtual machine's) CPU time across all CPUs, in nanoseconds.
        var systemCPUUsage: UInt64?
        var onlineCPUs: UInt32?
        enum CodingKeys: String, CodingKey { case cpuUsage = "cpu_usage", systemCPUUsage = "system_cpu_usage", onlineCPUs = "online_cpus" }
        init(cpuUsage: CPUUsage?, systemCPUUsage: UInt64?, onlineCPUs: UInt32?) {
            self.cpuUsage = cpuUsage; self.systemCPUUsage = systemCPUUsage; self.onlineCPUs = onlineCPUs
        }
    }
    struct MemoryStats: Decodable, Sendable, Equatable {
        var usage: UInt64?
        var limit: UInt64?
        /// cgroup counters: `inactive_file` on cgroup v2, `total_inactive_file` on v1.
        var stats: [String: UInt64]?

        enum CodingKeys: String, CodingKey { case usage, limit, stats }
        init(usage: UInt64?, limit: UInt64?, stats: [String: UInt64]?) {
            self.usage = usage; self.limit = limit; self.stats = stats
        }
        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            usage = try c.decodeIfPresent(UInt64.self, forKey: .usage)
            limit = try c.decodeIfPresent(UInt64.self, forKey: .limit)
            // Keep the integer counters; skip anything else a runtime puts there.
            stats = try c.decodeIfPresent([String: LossyUInt64].self, forKey: .stats)?.compactMapValues(\.value)
        }
    }
    struct NetworkStats: Decodable, Sendable, Equatable {
        var rxBytes: UInt64?
        var txBytes: UInt64?
        enum CodingKeys: String, CodingKey { case rxBytes = "rx_bytes", txBytes = "tx_bytes" }
    }
    struct BlkioEntry: Decodable, Sendable, Equatable {
        var op: String?
        var value: UInt64?
    }
    struct BlkioStats: Decodable, Sendable, Equatable {
        var ioServiceBytesRecursive: [BlkioEntry]?
        enum CodingKeys: String, CodingKey { case ioServiceBytesRecursive = "io_service_bytes_recursive" }
    }
    struct PidsStats: Decodable, Sendable, Equatable {
        var current: UInt64?
        var limit: UInt64?
    }

    var read: String?
    var preread: String?
    var cpuStats: CPUStats?
    var precpuStats: CPUStats?
    var memoryStats: MemoryStats?
    var networks: [String: NetworkStats]?
    var blkioStats: BlkioStats?
    var pidsStats: PidsStats?

    enum CodingKeys: String, CodingKey {
        case read, preread, networks
        case cpuStats = "cpu_stats", precpuStats = "precpu_stats", memoryStats = "memory_stats"
        case blkioStats = "blkio_stats", pidsStats = "pids_stats"
    }
}

/// A JSON value kept only when it is a non-negative integer.
struct LossyUInt64: Decodable {
    var value: UInt64?
    init(from decoder: any Decoder) throws {
        value = try? decoder.singleValueContainer().decode(UInt64.self)
    }
}

/// `GET /version`, for the runtime's name and API version.
struct DockerVersion: Decodable, Sendable, Equatable {
    struct Platform: Decodable, Sendable, Equatable {
        var name: String?
        enum CodingKeys: String, CodingKey { case name = "Name" }
    }
    var version: String?
    var apiVersion: String?
    var operatingSystem: String?
    var platform: Platform?
    enum CodingKeys: String, CodingKey { case version = "Version", apiVersion = "ApiVersion", operatingSystem = "Os", platform = "Platform" }
}

/// `GET /info`, for the virtual machine's size.
struct DockerInfo: Decodable, Sendable, Equatable {
    var cpuCount: Int?
    var memoryTotal: Int64?
    var operatingSystem: String?
    var name: String?
    var cgroupVersion: String?
    enum CodingKeys: String, CodingKey {
        case cpuCount = "NCPU", memoryTotal = "MemTotal", operatingSystem = "OperatingSystem", name = "Name"
        case cgroupVersion = "CgroupVersion"
    }
}
