import Foundation

/// Totals for one ecosystem, for the by-language bar.
public struct EcosystemSummary: Sendable, Codable, Equatable {
    /// The family.
    public var ecosystem: Ecosystem
    /// Tools found.
    public var toolCount: Int
    /// Allocated bytes of shared caches and stores.
    public var cacheBytes: UInt64
    /// Allocated bytes of dependency and build-output folders.
    public var dependencyBytes: UInt64
    /// Allocated bytes of installed toolchains.
    public var toolchainBytes: UInt64
}

/// Dependency folders under the chosen roots, measured.
public struct DependencyReport: Sendable, Codable {
    /// Roots searched (canonical).
    public var roots: [String]
    /// Paths not entered.
    public var excluded: [String]
    /// The folders, largest first when sizes were measured.
    public var folders: [DependencyFolder]
    /// The folders counted together (and the stores they link to, when requested), each file once.
    public var combined: CombinedUsage?
    /// Installs and builds running now.
    public var runningJobs: [RunningJob]
    /// Search cost.
    public var directoriesVisited: Int
    /// Directories the search could not list.
    public var unreadableDirectories: Int
    /// Wall time of the search alone.
    public var searchSeconds: Double
    /// Cost of measuring, when sizes were measured.
    public var sizeMetrics: ScanMetrics?
    /// How cached sizes were validated.
    public var validation: String?
}

/// Finds and measures everything in the packages module: tools, caches, toolchains, dependency folders, running jobs.
public actor PackagesScanner {
    private let environment: MachineEnvironment
    private let adapters: [any EcosystemAdapter]
    private let sizes: SizeScanner
    private var findings: AdapterFindings?

    /// Creates a scanner.
    /// - Parameters:
    ///   - environment: Where to look; ``MachineEnvironment/current()`` for this Mac.
    ///   - adapters: The ecosystems to cover.
    ///   - sizeScanner: Measures folders; pass one with a loaded cache to reuse earlier walks.
    public init(environment: MachineEnvironment = .current(), adapters: [any EcosystemAdapter] = Adapters.all,
                sizeScanner: SizeScanner = SizeScanner()) {
        self.environment = environment
        self.adapters = adapters
        self.sizes = sizeScanner
    }

    /// The size scanner, for saving its cache.
    public var sizeScanner: SizeScanner { sizes }

    /// Runs every adapter once (files first; `--version` only where a file does not say). Cached for this scanner.
    public func detect(refresh: Bool = false) -> AdapterFindings {
        if let findings, !refresh { return findings }
        var all = AdapterFindings()
        for adapter in adapters { all.merge(adapter.inspect(environment)) }
        // Two locations can resolve to one folder (a variable pointing at the default); keep the first.
        var seen = Set<String>()
        all.caches = all.caches.filter { seen.insert($0.path).inserted }
        // A toolchain reached through a link into another one (a Homebrew JDK linked into
        // /Library/Java/JavaVirtualMachines) is the same files: keep the outer one only.
        let paths = all.toolchains.map(\.path)
        all.toolchains = all.toolchains.enumerated().filter { index, t in
            !paths.enumerated().contains { $0.offset != index && ScanRoots.isStrictlyInside(t.path, $0.element) }
                && paths.firstIndex(of: t.path) == index
        }.map(\.element)
        findings = all
        return all
    }

    /// Shared caches and stores, measured when `measure` is true (stores first, so linked projects compare).
    public func caches(measure: Bool = true) async -> (caches: [SharedCache], metrics: ScanMetrics?) {
        var caches = detect().caches
        guard measure else { return (caches, nil) }
        let result = await sizes.measure(caches.map(\.path))
        let reports = Dictionary(result.reports.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        for i in caches.indices { caches[i].size = reports[caches[i].path] }
        return (caches, result.metrics)
    }

    /// Installed toolchains with last use, measured when `measure` is true.
    public func toolchains(measure: Bool = true) async -> (toolchains: [Toolchain], metrics: ScanMetrics?) {
        var toolchains = detect().toolchains
        let resolver = LastUsedResolver(processes: environment.processList.processes())
        for i in toolchains.indices { toolchains[i].lastUsed = resolver.lastUsed(of: toolchains[i]) }
        guard measure else { return (toolchains, nil) }
        let result = await sizes.measure(toolchains.map(\.path))
        let reports = Dictionary(result.reports.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        for i in toolchains.indices { toolchains[i].size = reports[toolchains[i].path] }
        return (toolchains, result.metrics)
    }

    /// Installs and builds running now.
    public func runningJobs() -> [RunningJob] {
        RunningJobDetector.detect(environment.processList.processes())
    }

    /// Default roots for the dependency search: the home folder, without `~/Library`, the Trash,
    /// media libraries, and every folder an adapter already lists as a cache or toolchain.
    public func defaultRoots() -> (roots: [String], excluded: Set<String>) {
        let found = detect()
        var excluded = Set<String>()
        for path in [environment.home("Library"), environment.home(".Trash"), environment.home("Pictures"),
                     environment.home("Music"), environment.home("Movies")] {
            excluded.insert(ScanRoots.canonical(path) ?? path)
        }
        for cache in found.caches { excluded.insert(cache.path) }
        for toolchain in found.toolchains { excluded.insert(toolchain.path) }
        return ([ScanRoots.canonical(environment.home) ?? environment.home], excluded)
    }

    /// Finds dependency folders under `roots` (or the default roots), measures them, and works out last use.
    /// - Parameters:
    ///   - roots: Folders to search; nil for ``defaultRoots()``.
    ///   - measure: Measure each folder's size.
    ///   - includeLinkedStores: Also measure the package stores the folders name, and count them together.
    ///   - progress: Called with a short status line as the search and the measuring advance.
    public func dependencies(roots: [String]? = nil, measure: Bool = true, includeLinkedStores: Bool = false,
                             progress: (@Sendable (String) -> Void)? = nil) async -> DependencyReport {
        let defaults = defaultRoots()
        let chosen = roots ?? defaults.roots
        // Claimed cache and toolchain folders are skipped wherever the search goes.
        let excluded = defaults.excluded
        let finder = DependencyFinder(excludedPaths: excluded)
        let cancellation = ScanCancellation()
        let search = await withTaskCancellationHandler {
            await BackgroundWork.run { finder.find(in: chosen, cancellation: cancellation) }
        } onCancel: {
            cancellation.cancel()
        }
        var folders = search.folders
        progress?("Found \(folders.count) folders in \(search.directoriesVisited) directories")
        let processes = environment.processList.processes()
        let resolver = LastUsedResolver(processes: processes)

        var combined: CombinedUsage?
        var metrics: ScanMetrics?
        var validation: String?
        var accesses: [String: Date] = [:]
        if measure {
            let stores = includeLinkedStores ? Array(Set(folders.compactMap(\.linkedStore))).sorted() : []
            let result = await sizes.measure(stores + folders.map(\.path)) { done, total in
                progress?("Measured \(done) of \(total)")
            }
            let byPath = Dictionary(result.measurements.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
            for i in folders.indices {
                guard let m = byPath[folders[i].path] else { continue }
                folders[i].size = SizeReport(m)
                accesses[folders[i].path] = m.newestAccess.map { Date(timeIntervalSince1970: TimeInterval($0)) }
            }
            combined = result.combined
            metrics = result.metrics
            validation = result.validation
        }
        let snapshot = folders
        let accessSnapshot = accesses
        let resolved = await BackgroundWork.run {
            snapshot.map { resolver.lastUsed(of: $0, newestAccessInFolder: accessSnapshot[$0.path]) }
        }
        for i in folders.indices { folders[i].lastUsed = resolved[i] }
        if measure { folders.sort { ($0.size?.allocatedBytes ?? 0) > ($1.size?.allocatedBytes ?? 0) } }
        return DependencyReport(
            roots: chosen.compactMap { ScanRoots.canonical($0) }, excluded: excluded.sorted(), folders: folders, combined: combined,
            runningJobs: RunningJobDetector.detect(processes), directoriesVisited: search.directoriesVisited,
            unreadableDirectories: search.unreadableDirectories, searchSeconds: search.seconds, sizeMetrics: metrics,
            validation: validation)
    }

    /// Caches that do not lie inside another listed cache (Xcode's module cache sits inside DerivedData).
    /// Sum these, not all caches, or the nested ones count twice.
    public static func outermost(_ caches: [SharedCache]) -> [SharedCache] {
        caches.filter { c in !caches.contains { $0.id != c.id && ScanRoots.isStrictlyInside(c.path, $0.path) } }
    }

    /// Totals per ecosystem from measured caches, folders and toolchains. A toolchain kept inside a
    /// cache folder (rustup toolchains, Gradle distributions, Playwright browsers) is counted with the cache only.
    public static func summarize(tools: [DetectedTool], caches: [SharedCache], folders: [DependencyFolder],
                                 toolchains: [Toolchain]) -> [EcosystemSummary] {
        let toolchains = toolchains.filter { t in !caches.contains { ScanRoots.isInside(t.path, $0.path) } }
        let caches = Self.outermost(caches)
        return Ecosystem.allCases.compactMap { e in
            let s = EcosystemSummary(
                ecosystem: e, toolCount: tools.filter { $0.ecosystem == e }.count,
                cacheBytes: caches.filter { $0.ecosystem == e }.reduce(0) { $0 + ($1.size?.allocatedBytes ?? 0) },
                dependencyBytes: folders.filter { $0.kind.ecosystem == e }.reduce(0) { $0 + ($1.size?.allocatedBytes ?? 0) },
                toolchainBytes: toolchains.filter { $0.ecosystem == e }.reduce(0) { $0 + ($1.size?.allocatedBytes ?? 0) })
            let empty = s.toolCount == 0 && s.cacheBytes == 0 && s.dependencyBytes == 0 && s.toolchainBytes == 0
            return empty ? nil : s
        }
    }
}
