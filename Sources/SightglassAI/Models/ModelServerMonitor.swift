import Foundation
import SightglassDeveloper
import SightglassEngine

/// Asks one endpoint what it serves.
public struct ModelServerProbe: Sendable {
    private let http: any HTTPClient
    private let rates = CounterRates()
    /// Seconds before a server counts as not answering.
    public var timeout: Double

    /// A probe over `http`, which must only allow loopback hosts.
    public init(http: any HTTPClient, timeout: Double = 1) { self.http = http; self.timeout = timeout }

    /// What answered at `endpoint`, or why nothing did.
    public func probe(_ endpoint: ModelServerEndpoint, now: Date) async -> Result<(name: String, version: String?, models: [LocalModel]), SourceError> {
        do {
            switch endpoint.kind {
            case .ollama:
                let ps = try await get(endpoint, "/api/ps")
                let tags = (try? await get(endpoint, "/api/tags")).map(ModelServerParsers.ollamaTags) ?? [:]
                let version = (try? await get(endpoint, "/api/version")).flatMap(ModelServerParsers.ollamaVersion)
                let models = try ModelServerParsers.ollamaRunning(ps, onDisk: tags, now: now)
                return .success(("Ollama", version, models))
            case .lmStudio:
                let models = try ModelServerParsers.lmStudioModels(try await get(endpoint, "/api/v0/models"))
                return .success(("LM Studio", nil, models))
            case .openAICompatible:
                let listing = try ModelServerParsers.openAIModels(try await get(endpoint, "/v1/models"))
                var models = listing.models
                // llama.cpp and vLLM serve one model and describe it on /metrics, when that page is on.
                if models.count == 1, let page = try? await get(endpoint, "/metrics"),
                   let metrics = ServerMetrics.parse(String(decoding: page, as: UTF8.self)) {
                    if let speed = metrics.tokensPerSecond ?? metrics.generatedTokens.flatMap({ rates.rate(endpoint.id, value: $0, at: now) }) {
                        models[0].tokensPerSecond = .measured(speed)
                    }
                    if let used = metrics.contextInUse { models[0].contextInUse = .measured(used) }
                }
                return .success((listing.serverName ?? ModelServerKind.openAICompatible.displayName, nil, models))
            }
        } catch let error as SourceError {
            return .failure(error)
        } catch let error as HTTPClientError {
            return .failure(SourceError(error.message))
        } catch {
            return .failure(SourceError(String(describing: error)))
        }
    }

    private func get(_ endpoint: ModelServerEndpoint, _ path: String) async throws -> Data {
        guard let url = endpoint.url(path) else { throw SourceError("Bad address for \(endpoint.id)") }
        let response = try await http.send(HTTPRequest(url: url, timeout: timeout))
        guard response.status == 200 else { throw SourceError("\(path) answered HTTP \(response.status)") }
        return response.body
    }
}

/// How often the model-server reader does each part while something watches.
public struct ModelServerConfiguration: Sendable, Equatable {
    /// Endpoints the user added (loopback only).
    public var userEndpoints: [ModelServerEndpoint]
    /// Default ports are probed at most this often while no server is found.
    public var defaultProbeInterval: TimeInterval
    /// Whether default ports are probed at all.
    public var probeDefaultPorts: Bool

    /// Probes default ports at most once a minute.
    public init(userEndpoints: [ModelServerEndpoint] = [], defaultProbeInterval: TimeInterval = 60, probeDefaultPorts: Bool = true) {
        self.userEndpoints = userEndpoints; self.defaultProbeInterval = defaultProbeInterval; self.probeDefaultPorts = probeDefaultPorts
    }
}

/// Finds local model servers and reads what they hold and what they cost.
///
/// A server is found three ways: a process the engine classifies as a model server (its
/// listening ports are then asked), an endpoint the user added, or a default port that answers
/// with the right shape. Only loopback addresses are contacted. With no model-server process,
/// no user endpoint and nothing on the default ports, a poll is the process sweep plus, at most
/// once a minute, three refused loopback connections.
public actor ModelServerMonitor {
    private var configuration: ModelServerConfiguration
    private let processes: any ProcessSource
    private let ports: any PortSource
    private let gpu: (any GPUSource)?
    private let probe: ModelServerProbe
    private let clock: any EngineClock
    private let wallClock: any AIClock

    private var classifier = OwnerClassifier()
    private var lastSweep: ProcessSweep?
    private var lastSweepAt: MonotonicTime?
    private var lastDefaultProbe: MonotonicTime?
    /// Default endpoints that answered last time; asked on every poll while they keep answering.
    private var liveDefaults: Set<ModelServerEndpoint> = []

    /// A monitor; the defaults read this Mac.
    public init(configuration: ModelServerConfiguration = ModelServerConfiguration(),
                processes: any ProcessSource = SystemProcessSource(), ports: any PortSource = SystemPortSource(),
                gpu: (any GPUSource)? = SystemGPUSource(),
                http: any HTTPClient = RestrictedHTTPClient(allowedHosts: RestrictedHTTPClient.loopbackHosts),
                clock: any EngineClock = SystemClock(), wallClock: any AIClock = SystemAIClock()) {
        self.configuration = configuration; self.processes = processes; self.ports = ports; self.gpu = gpu
        self.probe = ModelServerProbe(http: http); self.clock = clock; self.wallClock = wallClock
    }

    /// Replaces the endpoints the user added.
    public func setUserEndpoints(_ endpoints: [ModelServerEndpoint]) { configuration.userEndpoints = endpoints }

    /// Maps an engine owner key to how its server is asked.
    static func kind(forOwnerKey key: String) -> ModelServerKind? {
        switch key {
        case "ollama": .ollama
        case "lm-studio": .lmStudio
        case "mlx", "llama-cpp": .openAICompatible
        default: nil
        }
    }

    /// One read.
    public func poll() async -> ModelServersReport {
        let now = wallClock.now()
        let tick = clock.now()
        let sweep = processes.sweep(includeThreads: false)
        let window = ProcessWindow(previous: lastSweep, current: sweep,
                                   elapsedSeconds: lastSweepAt.map { tick.seconds(since: $0) } ?? 0)
        lastSweep = sweep
        lastSweepAt = tick
        let owners = classifier.classify(sweep.processes).owners

        // Model-server processes, grouped by engine owner.
        var serverPids: [String: (name: String, pids: [Int32])] = [:]
        for (pid, owner) in owners where owner.id.kind == .modelServer {
            serverPids[owner.id.key, default: (owner.name, [])].pids.append(pid)
        }

        // Their listening ports (only read when such a process exists: a port pass walks file descriptors).
        var candidates: [(ModelServerEndpoint, ownerKey: String?)] = []
        var listeners: [ListeningPort] = []
        let needPorts = !serverPids.isEmpty || !configuration.userEndpoints.isEmpty || !liveDefaults.isEmpty
        if needPorts { listeners = ports.listeningPorts(includeUDP: false) }
        for (key, group) in serverPids {
            guard let kind = Self.kind(forOwnerKey: key) else { continue }
            let pidSet = Set(group.pids)
            for port in Set(listeners.filter { pidSet.contains($0.pid) }.map(\.port)).sorted() {
                if let endpoint = try? ModelServerEndpoint(kind: kind, port: port) { candidates.append((endpoint, key)) }
            }
        }
        for endpoint in configuration.userEndpoints where !candidates.contains(where: { $0.0.port == endpoint.port }) {
            candidates.append((endpoint, nil))
        }
        let probeDefaults = configuration.probeDefaultPorts
            && (lastDefaultProbe.map { tick.seconds(since: $0) >= configuration.defaultProbeInterval } ?? true)
        if probeDefaults { lastDefaultProbe = tick }
        for endpoint in ModelServerEndpoint.defaults where !candidates.contains(where: { $0.0.port == endpoint.port }) {
            if probeDefaults || liveDefaults.contains(endpoint) { candidates.append((endpoint, nil)) }
        }

        // Ask every candidate at once.
        let answers = await withTaskGroup(of: (Int, Result<(name: String, version: String?, models: [LocalModel]), SourceError>).self) { group in
            for (index, candidate) in candidates.enumerated() {
                group.addTask { [probe] in (index, await probe.probe(candidate.0, now: now)) }
            }
            var out: [Int: Result<(name: String, version: String?, models: [LocalModel]), SourceError>] = [:]
            for await (index, result) in group { out[index] = result }
            return out
        }

        var servers: [ModelServer] = []
        var answeredOwners = Set<String>()
        for (index, (endpoint, ownerKey)) in candidates.enumerated() {
            let isDefault = ownerKey == nil && !endpoint.userAdded
            guard let answer = answers[index] else { continue }
            switch answer {
            case .success(let found):
                if isDefault { liveDefaults.insert(endpoint) }
                if let ownerKey { answeredOwners.insert(ownerKey) }
                let cost = processCost(endpoint: endpoint, ownerKey: ownerKey, serverPids: serverPids, owners: owners,
                                       listeners: listeners, window: window)
                servers.append(ModelServer(endpoint: endpoint, name: found.name, version: found.version, reachable: true,
                                           unreachableReason: nil, models: found.models, process: cost, checkedAt: now))
            case .failure(let error):
                if isDefault { liveDefaults.remove(endpoint); continue }  // nothing there: not a server
                if ownerKey != nil { continue }                          // reported once per owner below
                servers.append(ModelServer(endpoint: endpoint, name: endpoint.kind.displayName, version: nil, reachable: false,
                                           unreachableReason: error.message, models: [], process: nil, checkedAt: now))
            }
        }
        // A model-server process that answered on no port: shown with its cost, marked unreachable.
        var joined = Set<String>()
        for (key, group) in serverPids.sorted(by: { $0.key < $1.key }) where !answeredOwners.contains(key) {
            guard let kind = Self.kind(forOwnerKey: key) else { continue }
            let pids = group.pids.sorted()
            let seen = candidates.first(where: { $0.ownerKey == key })?.0
            // No listener was seen for it (the port source cannot read every process's sockets). When a
            // server of its kind answered and is tied to these processes or to none, that is this
            // process: it joins that row instead of adding a second, "not listening" one.
            if seen == nil, let index = servers.firstIndex(where: { s in
                s.reachable && s.endpoint.kind == kind && !joined.contains(s.id)
                    && (s.process.map { !Set($0.pids).isDisjoint(with: pids) } ?? true)
            }) {
                joined.insert(servers[index].id)
                if servers[index].process == nil {
                    servers[index].process = cost(pids, window: window, basis: "Processes the engine attributes to \(group.name)")
                }
                continue
            }
            guard let endpoint = seen ?? (try? ModelServerEndpoint(kind: kind, port: 0)) else { continue }
            let reason = endpoint.port == 0 ? "Running, but not listening on any port Sightglass can see"
                : "Running, but did not answer on port \(endpoint.port)"
            servers.append(ModelServer(endpoint: endpoint, name: group.name, version: nil, reachable: false, unreachableReason: reason,
                                       models: [], process: cost(pids, window: window, basis: "Processes the engine attributes to \(group.name)"),
                                       checkedAt: now))
        }
        servers.sort { ($0.endpoint.port, $0.endpoint.kind.rawValue) < ($1.endpoint.port, $1.endpoint.kind.rawValue) }

        let gpuReading = gpu?.readGPU().utilization ?? .unavailable(String(localized: "No GPU source", bundle: .sightglass))
        let none: String? = servers.isEmpty
            ? "No model server is running: no Ollama, LM Studio, MLX or llama.cpp process, and nothing answered on ports "
                + ModelServerEndpoint.defaults.map { String($0.port) }.joined(separator: ", ")
            : nil
        return ModelServersReport(servers: servers, systemGPU: gpuReading,
                                  systemGPUNote: "Whole-GPU load beside the servers: a correlation, since macOS does not say which process uses the GPU",
                                  noneFoundReason: none, takenAt: now)
    }

    private func processCost(endpoint: ModelServerEndpoint, ownerKey: String?, serverPids: [String: (name: String, pids: [Int32])],
                             owners: [Int32: Owner], listeners: [ListeningPort], window: ProcessWindow) -> ServerProcessCost? {
        if let ownerKey, let group = serverPids[ownerKey] {
            return cost(group.pids.sorted(), window: window, basis: "Processes the engine attributes to \(group.name)")
        }
        // Found by port. When the engine owns the listener as a model server, the whole owner is the
        // server. Otherwise the owner is something larger (a coding agent that started it, a terminal,
        // Docker), so only the listening process and the processes it started are counted.
        var listening = listeners
        if listening.isEmpty { listening = ports.listeningPorts(includeUDP: false) }
        guard let pid = listening.first(where: { $0.port == endpoint.port })?.pid else { return nil }
        if let owner = owners[pid], owner.id.kind == .modelServer {
            let pids = owners.filter { $0.value.id == owner.id }.map(\.key).sorted()
            return cost(pids, window: window, basis: "\(owner.name), which listens on port \(endpoint.port)")
        }
        let tree = Self.descendants(of: pid, in: window.current.processes)
        let name = window.byPid[pid]?.executableName ?? "pid \(pid)"
        let within = owners[pid].map { " (started within \($0.name))" } ?? ""
        return cost(tree, window: window,
                    basis: "\(name), the process listening on port \(endpoint.port), and the processes it started\(within)")
    }

    /// `root` and every process below it, by parent pid.
    static func descendants(of root: Int32, in processes: [ProcessCounters]) -> [Int32] {
        var children: [Int32: [Int32]] = [:]
        for p in processes where p.pid != p.parentPid { children[p.parentPid, default: []].append(p.pid) }
        var out: [Int32] = []
        var queue = [root]
        var seen = Set<Int32>()
        while let next = queue.popLast() {
            guard seen.insert(next).inserted else { continue }
            out.append(next)
            queue.append(contentsOf: children[next] ?? [])
        }
        return out.sorted()
    }

    private func cost(_ pids: [Int32], window: ProcessWindow, basis: String) -> ServerProcessCost {
        let readable = pids.filter { window.byPid[$0] != nil }
        let footprint: Reading<UInt64> = readable.isEmpty
            ? .unavailable(String(localized: "Its processes belong to another user and cannot be read without the helper", bundle: .sightglass))
            : .measured(window.memory(readable))
        return ServerProcessCost(pids: pids, footprintBytes: footprint,
                                 cpu: readable.isEmpty ? .unavailable(String(localized: "Not readable", bundle: .sightglass)) : window.cpu(readable),
                                 energyWatts: readable.isEmpty ? .unavailable(String(localized: "Not readable", bundle: .sightglass)) : window.energy(readable), basis: basis)
    }
}
