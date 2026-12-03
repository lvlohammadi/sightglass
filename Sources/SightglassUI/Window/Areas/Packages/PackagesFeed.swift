import Foundation
import SightglassEngine
import SightglassPackages
import Synchronization

/// One scan of package managers, caches, dependency folders and toolchains.
struct PackagesUpdate: Sendable {
    var tools: [DetectedTool]
    var caches: [SharedCache]
    var toolchains: [Toolchain]
    var folders: [DependencyFolder]
    var jobs: [RunningJob]
    var summaries: [EcosystemSummary]
    /// The root each folder was found under, for clean-up proposals.
    var roots: [String]
}

/// What the Packages area reads. Live: `PackagesScanner`; previews and tests: fixed data.
/// Replaced by an adapter over `model.packages` once that store exists.
protocol PackagesFeed: Sendable {
    /// Scans once. Scans are expensive, so this runs on appear and on Refresh only.
    func scan() async -> PackagesUpdate
    /// Proposals for what the user selected; nothing runs.
    func proposals(caches: [SharedCache], folders: [DependencyFolder], toolchains: [Toolchain], roots: [String]) -> [CleanupProposal]
    /// Runs proposals the user confirmed, each against the exact preview that was shown.
    func run(_ proposals: [CleanupProposal]) async -> [String]
}

final class LivePackagesFeed: PackagesFeed {
    private let scanner = PackagesScanner()
    /// Folders searched for dependency folders; nil means the scan folders from Settings, read at each scan.
    private let roots: [String]?

    init(roots: [String]? = nil) { self.roots = roots }

    func scan() async -> PackagesUpdate {
        let tools = await scanner.detect().tools
        async let caches = scanner.caches(measure: true).caches
        async let toolchains = scanner.toolchains(measure: true).toolchains
        let deps = await scanner.dependencies(roots: roots ?? ScanFolders.paths(), measure: true)
        let (c, t) = await (caches, toolchains)
        return PackagesUpdate(tools: tools, caches: PackagesScanner.outermost(c), toolchains: t, folders: deps.folders,
                              jobs: deps.runningJobs, summaries: PackagesScanner.summarize(tools: tools, caches: c, folders: deps.folders, toolchains: t),
                              roots: deps.roots)
    }

    func proposals(caches: [SharedCache], folders: [DependencyFolder], toolchains: [Toolchain], roots: [String]) -> [CleanupProposal] {
        PackagesProposals.make(caches: caches, folders: folders, toolchains: toolchains, roots: roots)
    }

    func run(_ proposals: [CleanupProposal]) async -> [String] {
        let executor = CleanupExecutor()
        return proposals.map { p in "\(p.title): \(executor.execute(p, confirmedPreview: p.preview, dryRun: false))" }
    }
}

enum PackagesProposals {
    static func make(caches: [SharedCache], folders: [DependencyFolder], toolchains: [Toolchain] = [], roots: [String],
                     planner: CleanupPlanner = CleanupPlanner()) -> [CleanupProposal] {
        caches.map { planner.propose(cache: $0) }
            + folders.map { f in planner.propose(folder: f, root: roots.first { f.path.hasPrefix($0 + "/") } ?? (f.projectPath as NSString).deletingLastPathComponent) }
            + toolchains.map { planner.propose(toolchain: $0) }
    }
}

/// Fixed data; `run` records instead of acting, so nothing is ever deleted in tests or renders.
final class PreviewPackagesFeed: PackagesFeed {
    let update: PackagesUpdate
    private let ran = Mutex<[CleanupProposal]>([])
    init(_ update: PackagesUpdate = PackagesPreviewData.update) { self.update = update }
    var runs: [CleanupProposal] { ran.withLock { $0 } }
    func scan() async -> PackagesUpdate { update }
    func proposals(caches: [SharedCache], folders: [DependencyFolder], toolchains: [Toolchain], roots: [String]) -> [CleanupProposal] {
        // The previews are the planner's own; its guards check the real disk, where these invented
        // paths do not exist, so they are cleared here. Nothing runs either way: `run` only records.
        PackagesProposals.make(caches: caches, folders: folders, toolchains: toolchains, roots: roots, planner: CleanupPlanner(usage: NoUseProbe()))
            .map { p in var p = p; p.blockers = []; return p }
    }
    func run(_ proposals: [CleanupProposal]) async -> [String] {
        ran.withLock { $0 += proposals }
        return proposals.map { "\($0.title): recorded, not run" }
    }
}

/// Says no folder is in use, without looking.
struct NoUseProbe: FolderUseProbing {
    func uses(folder: String, project: String) -> [FolderUse] { [] }
}

@MainActor @Observable
final class PackagesViewModel {
    private(set) var phase: FeedPhase = .loading
    private(set) var update: PackagesUpdate?
    var selectedFolders: Set<String> = []
    var selectedCaches: Set<String> = []
    /// Toolchains chosen for their manager's uninstall command.
    var selectedToolchains: Set<String> = []
    /// Proposals waiting for confirmation.
    var pending: [CleanupProposal] = []
    private(set) var results: [String] = []
    @ObservationIgnored let feed: any PackagesFeed
    @ObservationIgnored private var task: Task<Void, Never>?

    init(feed: any PackagesFeed) { self.feed = feed }

    func activate() {
        guard task == nil, update == nil else { return }
        task = Task { [weak self] in
            guard let self else { return }
            let update = await feed.scan()
            self.receive(update)
        }
    }

    func deactivate() { task?.cancel(); task = nil }

    func refresh() { update = nil; phase = .loading; task = nil; activate() }

    func receive(_ update: PackagesUpdate) {
        self.update = update
        phase = .ready
        // A ticked folder, cache or toolchain the new scan no longer lists is let go, so
        // "Clean selected" is never left offering what is not on screen.
        selectedFolders.formIntersection(update.folders.map(\.path))
        selectedCaches.formIntersection(update.caches.map(\.id))
        selectedToolchains.formIntersection(update.toolchains.map(\.id))
        // Only measured folders feed the insights; preview data never does.
        if feed is LivePackagesFeed { DiskHoldingsFeed.record(update.folders, caches: update.caches) }
    }

    func markUnavailable(_ reason: String) { phase = .unavailable(reason) }

    /// Builds the proposals for the selection and shows them for confirmation.
    func reviewSelection() {
        guard let u = update else { return }
        pending = feed.proposals(caches: u.caches.filter { selectedCaches.contains($0.id) },
                                 folders: u.folders.filter { selectedFolders.contains($0.path) },
                                 toolchains: u.toolchains.filter { selectedToolchains.contains($0.id) }, roots: u.roots)
    }

    func confirm() async {
        let allowed = pending.filter(\.isAllowed)
        pending = []
        results = await feed.run(allowed)
        selectedFolders = []; selectedCaches = []; selectedToolchains = []
    }

    var selectedBytes: UInt64 {
        guard let u = update else { return 0 }
        return u.folders.filter { selectedFolders.contains($0.path) }.reduce(0) { $0 + ($1.size?.allocatedBytes ?? 0) }
            + u.caches.filter { selectedCaches.contains($0.id) }.reduce(0) { $0 + ($1.size?.allocatedBytes ?? 0) }
            + u.toolchains.filter { selectedToolchains.contains($0.id) }.reduce(0) { $0 + ($1.size?.exclusiveBytes.value ?? 0) }
    }

    /// The proposals waiting for confirmation that uninstall a toolchain.
    var pendingUninstalls: Set<String> {
        Set(pending.map(\.id)).intersection(update?.toolchains.map(\.id) ?? [])
    }
}

extension Confirmation {
    /// What a set of clean-up proposals will do: each exact command or path, refusals with their reason, and the total.
    /// `uninstalls` names the proposals that remove a toolchain: when every allowed one does, the card says Uninstall.
    static func of(_ proposals: [CleanupProposal], uninstalls: Set<String> = []) -> Confirmation {
        let allowed = proposals.filter(\.isAllowed)
        var lines = allowed.map(\.preview)
        lines += proposals.filter { !$0.isAllowed }.map { "Skipped \($0.title): \($0.blockers.map(\.description).joined(separator: "; "))" }
        let total = allowed.reduce(Reading<UInt64>.measured(0)) { $0.combined(with: $1.expectedFreedBytes, +) }
        let runsCommand = allowed.contains { if case .runCommand = $0.action { true } else { false } }
        let frees = total.value.map { "Frees \(Format.diskBytes($0).text)" + (total.isEstimated ? " (≈)" : "") }
        if !allowed.isEmpty, allowed.allSatisfy({ uninstalls.contains($0.id) }) {
            return Confirmation(title: allowed.count == 1 ? "Uninstall \(allowed[0].title)?" : "Uninstall \(allowed.count) toolchains?",
                                lines: lines, total: frees, verb: "Uninstall", irreversible: true)
        }
        return Confirmation(title: allowed.count == 1 ? "Clean \(allowed[0].title)?" : "Clean \(allowed.count) items?",
                            lines: lines, total: frees, verb: runsCommand ? "Clean" : "Move to Trash", irreversible: runsCommand)
    }
}
