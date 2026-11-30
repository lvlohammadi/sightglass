import AppKit
import Foundation
import Observation
import SightglassEngine
import SightglassPackages

/// Checks app updates. Live: `AppUpdatesChecker`; previews, renders and tests: fixed data.
protocol AppUpdatesChecking: Sendable {
    func check(sources: Set<UpdateSourceKind>) async -> AppUpdatesReport
}

struct LiveAppUpdatesChecker: AppUpdatesChecking {
    func check(sources: Set<UpdateSourceKind>) async -> AppUpdatesReport {
        await Task.detached(priority: .background) {
            await AppUpdatesChecker(environment: .current()).check(sources: sources)
        }.value
    }
}

/// App updates for the Packages area and the Developer panel's row.
///
/// Off until a source is switched on (Settings › Privacy › Connections, or the first-use card).
/// With a source on, it checks at most every `interval` and when asked, at background priority,
/// and never by itself on battery in Efficient mode. Nothing is downloaded or installed: each
/// update runs the source's own action, only on a click, after the exact action was shown.
@MainActor @Observable
final class AppUpdatesStore {
    static let shared = AppUpdatesStore()
    /// The shortest time between automatic checks.
    static let interval: TimeInterval = 6 * 3600
    static let lastCheckKey = UpdateCheckKeys.appUpdates
    static let reportKey = "updates.lastReport"
    static let notifyKey = "updates.notify"
    static let seenKey = "updates.notified"

    private(set) var report: AppUpdatesReport?
    private(set) var checking = false
    /// Output of the command running now, line by line, and its title.
    private(set) var output: [String] = []
    private(set) var runningTitle: String?
    /// Actions waiting for confirmation.
    var pending: [AppUpdate] = []

    @ObservationIgnored let connections: OutboundConnections
    @ObservationIgnored private let checker: any AppUpdatesChecking
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored var post: AlertNotifier.Post = AlertNotifier.systemPost
    /// What the automatic check needs to know about power: the mode and whether the Mac runs on battery.
    @ObservationIgnored var conditions: @MainActor () -> (mode: PerformanceMode, onBattery: Bool) = { (.balanced, false) }

    init(connections: OutboundConnections = .shared, checker: any AppUpdatesChecking = LiveAppUpdatesChecker(),
         defaults: UserDefaults = .standard, report: AppUpdatesReport? = nil) {
        self.connections = connections
        self.checker = checker
        self.defaults = defaults
        UpdateCheckKeys.migrate(defaults)
        if let report {
            self.report = report
        } else if let data = defaults.data(forKey: Self.reportKey) {
            self.report = try? JSONDecoder().decode(AppUpdatesReport.self, from: data)
        }
    }

    /// The sources switched on.
    var enabledSources: Set<UpdateSourceKind> {
        Set(UpdateSourceKind.allCases.filter { connections.isOn(.of($0)) })
    }

    var isOn: Bool { !enabledSources.isEmpty }

    var lastCheck: Date? { defaults.object(forKey: Self.lastCheckKey) as? Date }

    /// Updates from sources still switched on.
    var updates: [AppUpdate] {
        let on = enabledSources
        return (report?.updates ?? []).filter { on.contains($0.source) }
    }

    /// Whether an automatic check is due. A check the person asks for is always allowed.
    static func isDue(lastCheck: Date?, now: Date, mode: PerformanceMode, onBattery: Bool) -> Bool {
        if onBattery && mode == .efficient { return false }
        guard let lastCheck else { return true }
        return now.timeIntervalSince(lastCheck) >= interval
    }

    /// Starts the hourly look at whether a check is due. Does nothing while every source is off.
    func start() {
        guard loop == nil else { return }
        loop = Task(priority: .background) { [weak self] in
            while !Task.isCancelled {
                await self?.checkIfDue()
                try? await Task.sleep(for: .seconds(3600), tolerance: .seconds(600))
            }
        }
    }

    func stop() { loop?.cancel(); loop = nil }

    func checkIfDue(now: Date = Date()) async {
        guard isOn, !checking else { return }
        let c = conditions()
        guard Self.isDue(lastCheck: lastCheck, now: now, mode: c.mode, onBattery: c.onBattery) else { return }
        await check(notify: true)
    }

    /// Checks the switched-on sources now.
    func check(notify: Bool = false) async {
        guard isOn, !checking else { return }
        checking = true
        defer { checking = false }
        let result = await checker.check(sources: enabledSources)
        report = result
        defaults.set(result.checkedAt, forKey: Self.lastCheckKey)
        if let data = try? JSONEncoder().encode(result) { defaults.set(data, forKey: Self.reportKey) }
        if notify { notifyNew(result) }
    }

    /// Posts one notification for updates not announced before, when the person turned notifications on.
    func notifyNew(_ result: AppUpdatesReport) {
        guard defaults.bool(forKey: Self.notifyKey) else { return }
        let seen = Set(defaults.stringArray(forKey: Self.seenKey) ?? [])
        let keys = result.updates.map { "\($0.id)@\($0.available.value ?? "")" }
        let fresh = keys.filter { !seen.contains($0) }
        defaults.set(keys, forKey: Self.seenKey)
        guard !fresh.isEmpty else { return }
        let names = result.updates.filter { fresh.contains("\($0.id)@\($0.available.value ?? "")") }.prefix(3).map(\.name)
        post(String(localized: "\(fresh.count) app updates available"), names.joined(separator: ", "), "app-updates-\(Int(result.checkedAt.timeIntervalSince1970))")
    }

    // MARK: Updating

    /// Shows the actions for confirmation; nothing runs yet.
    func review(_ updates: [AppUpdate]) { pending = updates }

    /// Runs the confirmed actions in order: commands with their output shown, pages and apps opened.
    func confirm(open: @MainActor (URL) -> Void = { NSWorkspace.shared.open($0) }) async {
        let todo = pending
        pending = []
        for update in todo {
            switch update.action {
            case .command(let command):
                runningTitle = command.displayString
                output = ["$ " + command.displayString]
                let status = await CommandStream.run(command) { [weak self] line in
                    Task { @MainActor in self?.output.append(line) }
                }
                try? await Task.sleep(for: .milliseconds(100))
                output.append(status == 0 ? String(localized: "Finished.") : String(localized: "Exited with status \(status)."))
                runningTitle = nil
            case .open(let url): open(url)
            case .openApp(let path): open(URL(fileURLWithPath: path))
            case .openSoftwareUpdate:
                if let url = URL(string: "x-apple.systempreferences:com.apple.Software-Update-Settings.extension") { open(url) }
            }
        }
    }
}

extension Confirmation {
    /// What a set of app updates will do: each exact command or page, running apps flagged first.
    static func of(updates: [AppUpdate]) -> Confirmation {
        var lines: [String] = []
        for u in updates where u.isRunning {
            lines.append(String(localized: "\(u.name) is running. Quit it first, or it finishes updating the next time it opens."))
        }
        lines += updates.map { "\($0.name) \($0.installed.value ?? "—") → \($0.available.value ?? "—"): \($0.action.preview)" }
        let runsCommand = updates.contains { if case .command = $0.action { true } else { false } }
        let size = updates.compactMap(\.sizeBytes).reduce(0, +)
        return Confirmation(title: updates.count == 1 ? String(localized: "Update \(updates[0].name)?") : String(localized: "Update \(updates.count) items?"),
                            lines: lines, total: size > 0 ? String(localized: "Downloads about \(Format.diskBytes(size).text)") : nil,
                            verb: runsCommand ? String(localized: "Update") : String(localized: "Open"), irreversible: false)
    }
}
