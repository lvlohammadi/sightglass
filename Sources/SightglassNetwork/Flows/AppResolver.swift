import Foundation
import SightglassEngine
import Synchronization

/// Looks up the owner (app, agent, runtime, process) a pid belongs to.
public protocol OwnerLookup: Sendable {
    /// The owner of `pid`, or nil when the process is gone or unreadable.
    func owner(of pid: Int32, processName: String) -> Owner?
}

/// Owners from the engine's attribution: one owner per process, the same rows the rest of
/// Sightglass shows. A process sweep runs only when a pid has not been seen yet.
public final class EngineOwnerLookup: OwnerLookup, @unchecked Sendable {
    private struct Cache {
        var owners: [Int32: (name: String, owner: Owner)] = [:]
        /// Pids a sweep did not find (exited, or another user's): not swept for again.
        var missing: Set<String> = []
        var lastSweep: UInt64 = 0
    }

    private let source: any ProcessSource
    private let cache = Mutex(Cache())
    /// Kept across sweeps: its caches of bundles, signatures and responsible apps are what
    /// make a sweep cheap. A fresh classifier per sweep (1.0.1) cost about 75 ms each time.
    private let classifier = Mutex(OwnerClassifier())
    /// A sweep plus classification is 10–20 ms with a few hundred processes, and short-lived
    /// processes bring a new pid almost every sample: at most one every 5 s. A flow of a pid
    /// first seen in between is charged to its process name until the next sweep.
    private let minimumSweepInterval: UInt64 = 5_000_000_000

    /// Creates a lookup over a process source.
    public init(source: any ProcessSource = SystemProcessSource()) {
        self.source = source
    }

    /// Bundle-owner entries the kept classifier holds (tests: caches survive between sweeps).
    var classifierBundleCacheCount: Int { classifier.withLock { $0.cacheSizes.bundles + $0.cacheSizes.apps + $0.cacheSizes.direct } }

    public func owner(of pid: Int32, processName: String) -> Owner? {
        if let hit = cache.withLock({ $0.owners[pid] }), Self.sameProcess(hit.name, processName) {
            return hit.owner
        }
        let missKey = "\(pid):\(processName)"
        if cache.withLock({ $0.missing.contains(missKey) }) { return nil }
        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        let shouldSweep = cache.withLock { c in
            if c.lastSweep != 0 && now - c.lastSweep < minimumSweepInterval { return false }
            c.lastSweep = now
            return true
        }
        guard shouldSweep else { return nil }
        let sweep = source.sweep()
        let owners = classifier.withLock { $0.classify(sweep.processes).owners }
        let names = Dictionary(sweep.processes.map { ($0.pid, $0.name) }, uniquingKeysWith: { a, _ in a })
        return cache.withLock { c in
            for (p, owner) in owners { c.owners[p] = (names[p] ?? "", owner) }
            guard let hit = c.owners[pid], Self.sameProcess(hit.name, processName) else {
                if c.missing.count > 4096 { c.missing.removeAll() }
                c.missing.insert(missKey)
                return nil
            }
            return hit.owner
        }
    }

    /// The statistics interface truncates names differently from the process table; compare prefixes.
    static func sameProcess(_ a: String, _ b: String) -> Bool {
        if a.isEmpty || b.isEmpty { return true }
        let n = min(a.count, b.count, 15)
        return a.prefix(n) == b.prefix(n)
    }
}

/// Who a flow is charged to.
public struct AppRef: Hashable, Sendable, Codable, Identifiable {
    /// Stable key: the engine's owner key, or "process:<name>" for a process the engine could not read.
    public var key: String
    public var name: String
    public var kind: OwnerKind
    /// The app bundle the owner lives in, for its icon; nil for a plain process.
    public var bundlePath: String?
    public var id: String { key }

    /// Creates a reference.
    public init(key: String, name: String, kind: OwnerKind, bundlePath: String? = nil) {
        self.key = key; self.name = name; self.kind = kind; self.bundlePath = bundlePath
    }

    /// From an engine owner.
    public init(_ owner: Owner) {
        self.init(key: "\(owner.id.kind.rawValue):\(owner.id.key)", name: owner.name, kind: owner.id.kind)
        bundlePath = owner.bundlePath
    }

    /// For a process that has exited or cannot be read: charged under its own name.
    public static func process(named name: String) -> AppRef {
        let shown = name.isEmpty ? "Unknown process" : name
        return AppRef(key: "process:\(shown)", name: shown, kind: .process)
    }
}

/// Maps a flow to its app. The effective pid (the process the traffic is done for) wins over
/// the socket owner when the socket was delegated.
public struct AppResolver: Sendable {
    let lookup: any OwnerLookup

    /// Creates a resolver over an owner lookup.
    public init(lookup: any OwnerLookup) { self.lookup = lookup }

    /// The app a flow is charged to.
    public func app(for flow: FlowMetadata) -> AppRef {
        if flow.effectivePid > 0, flow.effectivePid != flow.pid,
           let owner = lookup.owner(of: flow.effectivePid, processName: "") {
            return AppRef(owner)
        }
        if let owner = lookup.owner(of: flow.pid, processName: flow.processName) {
            return AppRef(owner)
        }
        return .process(named: flow.processName)
    }
}
