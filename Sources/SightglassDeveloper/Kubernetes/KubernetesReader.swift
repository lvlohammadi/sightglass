import Foundation
import SightglassEngine

/// One pod as `kubectl get pods` and, when the metrics API answers, `kubectl top pods` see it.
public struct KubernetesPod: Sendable, Codable, Equatable, Identifiable {
    /// Namespace.
    public var namespace: String
    /// Pod name.
    public var name: String
    /// `Running`, `Pending`, `Succeeded`, `Failed` or `Unknown`; a waiting container's reason
    /// (`CrashLoopBackOff`, `ImagePullBackOff`) wins, as `kubectl` prints it.
    public var state: String
    /// Ready containers over all containers.
    public var ready: String
    /// Container restarts, summed.
    public var restarts: Int
    /// CPU in cores, from the metrics API.
    public var cpu: Reading<Double>
    /// Memory working set, from the metrics API.
    public var memoryBytes: Reading<UInt64>

    /// `namespace/name`.
    public var id: String { namespace + "/" + name }

    /// A pod.
    public init(namespace: String, name: String, state: String, ready: String, restarts: Int,
                cpu: Reading<Double>, memoryBytes: Reading<UInt64>) {
        self.namespace = namespace; self.name = name; self.state = state; self.ready = ready
        self.restarts = restarts; self.cpu = cpu; self.memoryBytes = memoryBytes
    }
}

/// What `kubectl` says about the current context.
public struct KubernetesState: Sendable, Codable, Equatable {
    /// The current context's name.
    public var context: String
    /// Its API server.
    public var server: String
    /// Why pods were not read (a remote cluster, an unreachable server); nil when they were.
    public var unreadReason: String?
    /// Namespaces, sorted.
    public var namespaces: [String]
    /// Pods in every namespace, by namespace then name.
    public var pods: [KubernetesPod]

    /// A state.
    public init(context: String, server: String, unreadReason: String? = nil, namespaces: [String], pods: [KubernetesPod]) {
        self.context = context; self.server = server; self.unreadReason = unreadReason; self.namespaces = namespaces; self.pods = pods
    }
}

/// Reads the current Kubernetes context through `kubectl`, if it is installed. Only a cluster
/// whose API server is on this Mac (loopback) is asked anything: Sightglass makes no network
/// calls beyond local sockets, so a remote context is named and left alone.
public struct KubernetesReader: Sendable {
    /// Runs `kubectl` with arguments; returns the exit status and standard output.
    public typealias Runner = @Sendable (_ arguments: [String]) throws -> (status: Int32, output: Data)

    let run: Runner

    /// A reader over a runner (tests pass fixtures).
    public init(run: @escaping Runner) { self.run = run }

    /// Where `kubectl` usually is; the first that exists is used.
    public static let paths = ["/usr/local/bin/kubectl", "/opt/homebrew/bin/kubectl", NSHomeDirectory() + "/.rd/bin/kubectl",
                               NSHomeDirectory() + "/.orbstack/bin/kubectl", "/Applications/Docker.app/Contents/Resources/bin/kubectl"]

    /// A reader over the installed `kubectl`, or nil when there is none (the runtime then does not appear).
    public static func installed(exists: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) },
                                 environment: [String: String] = ProcessInfo.processInfo.environment) -> KubernetesReader? {
        guard let kubectl = paths.first(where: exists) else { return nil }
        let runner = SystemCommandRunner()
        let env = commandEnvironment(environment)
        return KubernetesReader { arguments in
            let r = try runner.run(kubectl, arguments, environment: env, directory: nil, timeout: .seconds(10))
            return (r.status, r.stdout)
        }
    }

    /// What `kubectl` runs with: a fixed PATH and HOME, and `KUBECONFIG` when it is set, so the
    /// user's choice of config file is honoured exactly as `kubectl` itself would honour it.
    public static func commandEnvironment(_ environment: [String: String]) -> [String: String] {
        var env = ["PATH": "/usr/bin:/bin", "HOME": NSHomeDirectory()]
        if let config = environment["KUBECONFIG"], !config.isEmpty { env["KUBECONFIG"] = config }
        return env
    }

    /// True for an API server on this Mac.
    public static func isLocal(_ server: String) -> Bool {
        guard let host = URL(string: server)?.host?.lowercased() else { return false }
        return ["localhost", "127.0.0.1", "::1", "[::1]", "kubernetes.docker.internal", "host.docker.internal"].contains(host)
            || host.hasSuffix(".localhost") || isLoopbackIPv4(host)
    }

    /// True for `127.x.y.z` written as four decimal numbers. A name that merely starts with
    /// "127." (such as `127.example.com`) is another machine.
    static func isLoopbackIPv4(_ host: String) -> Bool {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 4 && parts.allSatisfy { UInt8($0) != nil } && parts[0] == "127"
    }

    /// The current context and, for a local cluster, its namespaces and pods. Nil when no context is set.
    public func read() -> KubernetesState? {
        guard let config = try? run(["config", "view", "--minify", "-o", "json"]), config.status == 0,
              let view = try? JSONDecoder().decode(ConfigView.self, from: config.output),
              let context = view.currentContext, !context.isEmpty else { return nil }
        let server = view.clusters?.first?.cluster.server ?? ""
        guard Self.isLocal(server) else {
            return KubernetesState(context: context, server: server,
                                   unreadReason: "The current context points at a cluster that is not on this Mac; Sightglass reads only local clusters",
                                   namespaces: [], pods: [])
        }
        guard let ns = try? run(["get", "namespaces", "-o", "json", "--request-timeout=5s"]), ns.status == 0,
              let pods = try? run(["get", "pods", "--all-namespaces", "-o", "json", "--request-timeout=5s"]), pods.status == 0 else {
            return KubernetesState(context: context, server: server, unreadReason: "The cluster did not answer", namespaces: [], pods: [])
        }
        let top = try? run(["top", "pods", "--all-namespaces", "--no-headers", "--request-timeout=5s"])
        let metrics = top.flatMap { $0.status == 0 ? Self.parseTop($0.output) : nil }
        return KubernetesState(context: context, server: server, namespaces: Self.parseNamespaces(ns.output),
                               pods: Self.parsePods(pods.output, metrics: metrics))
    }

    // MARK: Parsing

    struct ConfigView: Decodable {
        struct Named: Decodable { var cluster: Cluster }
        struct Cluster: Decodable { var server: String? }
        var currentContext: String?
        var clusters: [Named]?
        enum CodingKeys: String, CodingKey { case currentContext = "current-context", clusters }
    }

    struct List<Item: Decodable>: Decodable { var items: [Item] }
    struct Meta: Decodable { var name: String; var namespace: String?; var deletionTimestamp: String? }
    struct NamespaceItem: Decodable { var metadata: Meta }
    struct PodItem: Decodable {
        struct Status: Decodable {
            struct ContainerStatus: Decodable {
                struct State: Decodable {
                    struct Waiting: Decodable { var reason: String? }
                    struct Terminated: Decodable { var reason: String?; var exitCode: Int?; var signal: Int? }
                    var waiting: Waiting?
                    var terminated: Terminated?
                }
                var ready: Bool?
                var restartCount: Int?
                var state: State?
            }
            var phase: String?
            var reason: String?
            var containerStatuses: [ContainerStatus]?
        }
        struct Spec: Decodable { struct Container: Decodable { var name: String }; var containers: [Container]? }
        var metadata: Meta
        var spec: Spec?
        var status: Status?
    }

    static func parseNamespaces(_ data: Data) -> [String] {
        ((try? JSONDecoder().decode(List<NamespaceItem>.self, from: data))?.items ?? []).map(\.metadata.name).sorted()
    }

    /// `namespace name cpu memory` lines: `3m` is 0.003 cores, `1` one core; `45Mi`, `1Gi`, `900Ki`.
    static func parseTop(_ data: Data) -> [String: (cpu: Double, memory: UInt64)] {
        var out: [String: (Double, UInt64)] = [:]
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            let f = line.split(whereSeparator: \.isWhitespace).map(String.init)
            guard f.count >= 4, let cpu = cores(f[2]), let memory = bytes(f[3]) else { continue }
            out[f[0] + "/" + f[1]] = (cpu, memory)
        }
        return out
    }

    static func cores(_ s: String) -> Double? {
        if s.hasSuffix("m") { return Double(s.dropLast()).map { $0 / 1000 } }
        if s.hasSuffix("n") { return Double(s.dropLast()).map { $0 / 1e9 } }
        return Double(s)
    }

    static func bytes(_ s: String) -> UInt64? {
        let units: [(String, Double)] = [("Ki", 1024), ("Mi", 1_048_576), ("Gi", 1_073_741_824), ("Ti", 1_099_511_627_776),
                                         ("K", 1e3), ("M", 1e6), ("G", 1e9), ("T", 1e12)]
        for (suffix, factor) in units where s.hasSuffix(suffix) {
            return Double(s.dropLast(suffix.count)).map { UInt64($0 * factor) }
        }
        return UInt64(s)
    }

    /// The STATUS `kubectl get pods` prints: the pod's reason or phase, then the last container's
    /// waiting or terminated reason (`CrashLoopBackOff`, `Error`, `Completed`, `ExitCode:2`), and
    /// `Terminating` while the pod is being deleted.
    static func status(_ p: PodItem) -> String {
        var reason = p.status?.reason ?? p.status?.phase ?? "Unknown"
        for c in (p.status?.containerStatuses ?? []).reversed() {
            if let w = c.state?.waiting?.reason, !w.isEmpty { reason = w }
            else if let t = c.state?.terminated {
                if let r = t.reason, !r.isEmpty { reason = r }
                else if let signal = t.signal, signal != 0 { reason = "Signal:\(signal)" }
                else { reason = "ExitCode:\(t.exitCode ?? 0)" }
            }
        }
        if p.metadata.deletionTimestamp != nil, p.status?.reason != "NodeLost" { reason = "Terminating" }
        return reason
    }

    static func parsePods(_ data: Data, metrics: [String: (cpu: Double, memory: UInt64)]?) -> [KubernetesPod] {
        let items = (try? JSONDecoder().decode(List<PodItem>.self, from: data))?.items ?? []
        let noMetrics = "The metrics API did not answer"
        return items.map { p in
            let ns = p.metadata.namespace ?? "default"
            let statuses = p.status?.containerStatuses ?? []
            let total = max(p.spec?.containers?.count ?? statuses.count, statuses.count)
            let key = ns + "/" + p.metadata.name
            let m = metrics?[key]
            return KubernetesPod(namespace: ns, name: p.metadata.name, state: status(p),
                                 ready: "\(statuses.filter { $0.ready == true }.count)/\(total)",
                                 restarts: statuses.reduce(0) { $0 + ($1.restartCount ?? 0) },
                                 cpu: m.map { .measured($0.cpu) } ?? .unavailable(noMetrics),
                                 memoryBytes: m.map { .measured($0.memory) } ?? .unavailable(noMetrics))
        }.sorted { ($0.namespace, $0.name) < ($1.namespace, $1.name) }
    }
}
