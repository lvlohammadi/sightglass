import Foundation
import SightglassEngine

/// Checks the switched-on sources for newer versions of what is installed.
///
/// It only reads and lists. Nothing is downloaded or installed: each update carries the source's
/// own action, which runs only when the person clicks it. Homebrew is asked through
/// `brew outdated` with auto-update off; the App Store through the public lookup API by bundle
/// identifier; apps with their own feed by fetching that feed; macOS through `softwareupdate --list`.
public struct AppUpdatesChecker: Sendable {
    /// Where tools are found and run, and the process list for the "running" flag.
    public var environment: MachineEnvironment
    /// Makes the App Store and feed requests.
    public var fetcher: any HTTPFetching
    /// Folders searched for apps.
    public var appFolders: [String]
    /// The macOS version, for minimum-system checks.
    public var systemVersion: String
    /// The clock.
    public var now: @Sendable () -> Date
    /// Pause between App Store lookups once more than 20 are needed (Apple allows about 20 a minute).
    public var storeLookupSpacing: Duration = .seconds(3.1)

    /// Creates a checker.
    public init(environment: MachineEnvironment, fetcher: any HTTPFetching = SystemHTTPFetcher(), appFolders: [String]? = nil,
                systemVersion: String? = nil, now: @escaping @Sendable () -> Date = { Date() }) {
        self.environment = environment
        self.fetcher = fetcher
        self.appFolders = appFolders ?? InstalledApps.defaultFolders(home: environment.home)
        let v = ProcessInfo.processInfo.operatingSystemVersion
        self.systemVersion = systemVersion ?? "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
        self.now = now
    }

    /// Checks every source in `sources`; the others are reported as switched off.
    public func check(sources: Set<UpdateSourceKind>) async -> AppUpdatesReport {
        let apps = InstalledApps.scan(appFolders)
        let running = Set(environment.processList.processes().compactMap(\.executablePath))
        var updates: [AppUpdate] = []
        var statuses: [UpdateSourceStatus] = []
        for kind in UpdateSourceKind.allCases {
            guard sources.contains(kind) else {
                statuses.append(UpdateSourceStatus(source: kind, state: .skipped("Switched off"), itemsChecked: 0, checkedAt: nil))
                continue
            }
            let (found, status): ([AppUpdate], UpdateSourceStatus)
            switch kind {
            case .homebrew: (found, status) = homebrew(apps: apps)
            case .appStore: (found, status) = await appStore(apps: apps)
            case .appFeed: (found, status) = await feeds(apps: apps)
            case .macOS: (found, status) = macOS()
            }
            updates += found
            statuses.append(status)
        }
        // An app Homebrew manages is updated through Homebrew; drop the same app from other sources.
        let brewPaths = Set(updates.filter { $0.source == .homebrew }.compactMap(\.appPath))
        updates = updates.filter { $0.source == .homebrew || !($0.appPath.map(brewPaths.contains) ?? false) }
        for i in updates.indices {
            if let path = updates[i].appPath { updates[i].isRunning = running.contains { $0.hasPrefix(path + "/") } }
        }
        updates.sort { ($0.source, $0.name.lowercased()) < ($1.source, $1.name.lowercased()) }
        return AppUpdatesReport(updates: updates, sources: statuses, checkedAt: now())
    }

    // MARK: Homebrew

    func homebrew(apps: [InstalledApp]) -> ([AppUpdate], UpdateSourceStatus) {
        let at = now()
        guard let brew = environment.which("brew") else {
            return ([], UpdateSourceStatus(source: .homebrew, state: .skipped("Homebrew is not installed"), itemsChecked: 0, checkedAt: at))
        }
        let result = environment.commands.run(brew, ["outdated", "--json=v2", "--greedy"], searchPath: [], timeout: 120)
        guard result.status == 0, let entries = UpdateParsers.brewOutdated(Data(result.output.utf8)) else {
            let reason = result.timedOut ? "brew outdated did not answer in 120 s" : "brew outdated failed: \(result.errorOutput.prefix(200))"
            return ([], UpdateSourceStatus(source: .homebrew, state: .failed(reason), itemsChecked: 0, checkedAt: at))
        }
        let cache = environment.location(variables: ["HOMEBREW_CACHE"], default: environment.home("Library/Caches/Homebrew")).path
        let indexDate = ["api/cask.jws.json", "api/formula.jws.json"].compactMap { environment.modificationTime(join(cache, $0)) }.max()
        let byToken = Dictionary(apps.map { (Self.caskToken($0.path), $0) }, uniquingKeysWith: { a, _ in a })
        var out: [AppUpdate] = []
        for e in entries where !e.pinned {
            let installedText = e.installed.last
            let latest = "Homebrew lists this cask's version as latest; it is outdated because its download changed"
            let installed: Reading<String> = installedText.map { $0 == "latest" ? .unavailable(latest) : .measured($0) }
                ?? .unavailable(String(localized: "Homebrew lists no installed version", bundle: .sightglass))
            let available: Reading<String> = e.current == "latest" ? .unavailable(latest) : .measured(e.current)
            // Homebrew decided it is outdated; still never show a downgrade or an equal version as an update.
            if let i = installed.value, let a = available.value, !AppVersion.isNewer(a, than: i), AppVersion.compare(a, i) != nil { continue }
            let app = e.isCask ? byToken[e.name] : nil
            let command = ToolCommand(executable: brew, arguments: e.isCask ? ["upgrade", "--cask", e.name] : ["upgrade", e.name],
                                      effect: "Upgrades \(e.name) to \(e.current) with Homebrew")
            out.append(AppUpdate(id: "homebrew:\(e.isCask ? "cask" : "formula"):\(e.name)", name: app?.name ?? e.name, appPath: app?.path,
                                 bundleID: app?.bundleID, installed: installed, available: available, source: .homebrew, sizeBytes: nil,
                                 checkedAt: at, sourceDataDate: indexDate, action: .command(command)))
        }
        return (out, UpdateSourceStatus(source: .homebrew, state: .checked, itemsChecked: entries.count, checkedAt: at))
    }

    /// The cask token an app would have: "Visual Studio Code.app" → "visual-studio-code".
    static func caskToken(_ path: String) -> String {
        ((path as NSString).lastPathComponent as NSString).deletingPathExtension.lowercased()
            .replacingOccurrences(of: " ", with: "-")
    }

    // MARK: App Store

    func appStore(apps: [InstalledApp]) async -> ([AppUpdate], UpdateSourceStatus) {
        let at = now()
        let storeApps = apps.filter { $0.fromAppStore && $0.bundleID != nil }
        guard !storeApps.isEmpty else {
            return ([], UpdateSourceStatus(source: .appStore, state: .checked, itemsChecked: 0, checkedAt: at))
        }
        let mas = environment.which("mas")
        // With mas installed, its answer wins: it asks the App Store for the signed-in account's own
        // storefront, where versions can differ from the default one the lookup API answers for.
        let masOutdated: [Int: String]? = mas.flatMap { path in
            let r = environment.commands.run(path, ["outdated"], searchPath: [], timeout: 60)
            return r.status == 0 ? UpdateParsers.masOutdated(r.output) : nil
        }
        var out: [AppUpdate] = []
        var failures = 0
        for (index, app) in storeApps.enumerated() {
            if Task.isCancelled { break }
            if index >= 20 { try? await Task.sleep(for: storeLookupSpacing) }
            guard let bundle = app.bundleID,
                  var components = URLComponents(string: "https://itunes.apple.com/lookup") else { continue }
            // The bundle identifier is all that is sent: no storefront country, so Apple's default
            // storefront answers. An app sold only in other storefronts is counted as not answered.
            components.queryItems = [URLQueryItem(name: "bundleId", value: bundle), URLQueryItem(name: "entity", value: "macSoftware")]
            guard let url = components.url, let (data, status) = try? await fetcher.get(url), status == 200,
                  let store = UpdateParsers.storeLookup(data)?.first(where: { $0.bundleID == bundle }) else {
                failures += 1
                continue
            }
            guard let installed = app.shortVersion else { continue }
            if let masOutdated {
                guard let newer = masOutdated[store.trackID] else { continue }
                out.append(AppUpdate(id: "appstore:\(bundle)", name: app.name, appPath: app.path, bundleID: bundle, installed: .measured(installed),
                                     available: .measured(newer), source: .appStore,
                                     sizeBytes: newer == store.version ? store.sizeBytes : nil, checkedAt: at,
                                     action: .command(ToolCommand(executable: mas ?? "mas", arguments: ["upgrade", String(store.trackID)],
                                                                  effect: "Updates \(app.name) through the App Store"))))
                continue
            }
            guard AppVersion.isNewer(store.version, than: installed) else { continue }
            if let minimum = store.minimumSystemVersion, AppVersion.compare(minimum, systemVersion) == .orderedDescending { continue }
            let action: UpdateAction = if let mas {
                .command(ToolCommand(executable: mas, arguments: ["upgrade", String(store.trackID)], effect: "Updates \(app.name) through the App Store"))
            } else if let page = URL(string: "macappstore://apps.apple.com/app/id\(store.trackID)") {
                .open(page)
            } else {
                .openApp(path: app.path)
            }
            out.append(AppUpdate(id: "appstore:\(bundle)", name: app.name, appPath: app.path, bundleID: bundle, installed: .measured(installed),
                                 available: .measured(store.version), source: .appStore, sizeBytes: store.sizeBytes, checkedAt: at, action: action))
        }
        let state: UpdateSourceStatus.State = failures == storeApps.count
            ? .failed("itunes.apple.com did not answer for any app") : .checked
        return (out, UpdateSourceStatus(source: .appStore, state: state, itemsChecked: storeApps.count - failures, checkedAt: at))
    }

    // MARK: App feeds

    func feeds(apps: [InstalledApp]) async -> ([AppUpdate], UpdateSourceStatus) {
        let at = now()
        let feedApps = apps.filter { $0.feedURL != nil && !$0.fromAppStore }
        let fetcher = self.fetcher
        let system = systemVersion
        var out: [AppUpdate] = []
        var failures = 0
        // A few at a time: each request goes to a different vendor.
        await withTaskGroup(of: (InstalledApp, UpdateParsers.AppcastItem?, Bool).self) { group in
            var next = 0
            func add() {
                guard next < feedApps.count else { return }
                let app = feedApps[next]
                next += 1
                group.addTask {
                    guard let url = app.feedURL, let (data, status) = try? await fetcher.get(url), status == 200,
                          let items = UpdateParsers.appcast(data) else { return (app, nil, false) }
                    return (app, UpdateParsers.newestOffered(items, systemVersion: system), true)
                }
            }
            for _ in 0..<4 { add() }
            for await (app, item, ok) in group {
                add()
                if !ok { failures += 1; continue }
                guard let item, let update = Self.feedUpdate(app: app, item: item, at: at) else { continue }
                out.append(update)
            }
        }
        let state: UpdateSourceStatus.State = !feedApps.isEmpty && failures == feedApps.count ? .failed("No app's feed could be read") : .checked
        return (out, UpdateSourceStatus(source: .appFeed, state: state, itemsChecked: feedApps.count - failures, checkedAt: at))
    }

    /// The update a feed item offers, compared the way Sparkle compares: the item's build
    /// (`sparkle:version`) with the app's `CFBundleVersion`; when either is missing, the shown versions.
    static func feedUpdate(app: InstalledApp, item: UpdateParsers.AppcastItem, at: Date) -> AppUpdate? {
        let newer: Bool
        if let build = item.version, let installedBuild = app.build {
            newer = AppVersion.isNewer(build, than: installedBuild)
        } else if let short = item.shortVersion ?? item.version, let installed = app.shortVersion {
            newer = AppVersion.isNewer(short, than: installed)
        } else {
            newer = false
        }
        guard newer else { return nil }
        let installed: Reading<String> = app.shortVersion.map { .measured($0) } ?? .unavailable(String(localized: "The app's Info.plist has no version", bundle: .sightglass))
        let shown = item.shortVersion ?? item.version
        return AppUpdate(id: "feed:\(app.bundleID ?? app.path)", name: app.name, appPath: app.path, bundleID: app.bundleID, installed: installed,
                         available: shown.map { .measured($0) } ?? .unavailable(String(localized: "The feed names no version", bundle: .sightglass)), source: .appFeed,
                         sizeBytes: item.length, checkedAt: at, action: .openApp(path: app.path))
    }

    // MARK: macOS

    func macOS() -> ([AppUpdate], UpdateSourceStatus) {
        let at = now()
        let tool = environment.system("/usr/sbin/softwareupdate")
        guard environment.isExecutable(tool) else {
            return ([], UpdateSourceStatus(source: .macOS, state: .skipped("softwareupdate is missing"), itemsChecked: 0, checkedAt: at))
        }
        let result = environment.commands.run(tool, ["--list"], searchPath: [], timeout: 180)
        guard result.status == 0 else {
            let reason = result.timedOut ? "softwareupdate did not answer in 180 s" : "softwareupdate failed: \(result.errorOutput.prefix(200))"
            return ([], UpdateSourceStatus(source: .macOS, state: .failed(reason), itemsChecked: 0, checkedAt: at))
        }
        let entries = UpdateParsers.softwareUpdate(result.output + "\n" + result.errorOutput)
        let out = entries.compactMap { Self.systemUpdate($0, systemVersion: systemVersion, at: at) }
        return (out, UpdateSourceStatus(source: .macOS, state: .checked, itemsChecked: entries.count, checkedAt: at))
    }

    /// A macOS entry is compared with the running system; other Apple updates have no installed version to read.
    static func systemUpdate(_ e: UpdateParsers.SystemUpdate, systemVersion: String, at: Date) -> AppUpdate? {
        let isSystem = e.title.hasPrefix("macOS")
        if isSystem, let v = e.version, !AppVersion.isNewer(v, than: systemVersion) { return nil }
        let installed: Reading<String> = isSystem ? .measured(systemVersion)
            : .unavailable(String(localized: "softwareupdate does not report the installed version of this item", bundle: .sightglass))
        return AppUpdate(id: "macos:\(e.label)", name: e.title, appPath: nil, bundleID: nil, installed: installed,
                         available: e.version.map { .measured($0) } ?? .unavailable(String(localized: "softwareupdate names no version", bundle: .sightglass)), source: .macOS,
                         sizeBytes: e.sizeBytes, checkedAt: at, action: .openSoftwareUpdate)
    }
}
