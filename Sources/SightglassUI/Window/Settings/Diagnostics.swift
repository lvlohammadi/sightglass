import AppKit
import OSLog
import SightglassEngine

/// Settings › About › Copy diagnostics: what a bug report needs, as text on the clipboard.
/// The app's version and build, macOS, the chip, the app's own state, and the last hour of
/// Sightglass's log (errors and state changes only). No measurements, process or app names,
/// paths or addresses: the log never holds them in clear, and any home-folder path that
/// reaches the text is shortened to `~`.
enum Diagnostics {
    struct Facts: Equatable {
        var version: String
        var build: String
        var commit: String
        var macOS: String
        var chip: String
        var state: [(String, String)]

        static func == (a: Facts, b: Facts) -> Bool {
            a.version == b.version && a.build == b.build && a.commit == b.commit && a.macOS == b.macOS
                && a.chip == b.chip && a.state.map { "\($0.0)=\($0.1)" } == b.state.map { "\($0.0)=\($0.1)" }
        }
    }

    /// The text that is copied.
    static func report(_ facts: Facts, log: [String], home: String = NSHomeDirectory()) -> String {
        var lines = ["Sightglass \(facts.version) (build \(facts.build), \(facts.commit))",
                     "macOS \(facts.macOS)", "Chip: \(facts.chip)", ""]
        lines += facts.state.map { "\($0.0): \($0.1)" }
        lines += ["", "Log, last hour (\(log.count) entries):"]
        lines += log.isEmpty ? ["(none)"] : log
        return sanitise(lines.joined(separator: "\n"), home: home)
    }

    /// Paths under the home folder become `~/…`, and any other user's home folder `/Users/…`.
    static func sanitise(_ text: String, home: String) -> String {
        var text = home.count > 1 ? text.replacingOccurrences(of: home, with: "~") : text
        text = text.replacingOccurrences(of: #"/Users/[^/\s]+"#, with: "/Users/…", options: .regularExpression)
        return text
    }

    /// This process's entries in Sightglass's subsystem from the last hour, oldest first.
    static func recentLog(limit: Int = 300) -> [String] {
        guard let store = try? OSLogStore(scope: .currentProcessIdentifier) else { return [] }
        let since = store.position(date: Date().addingTimeInterval(-3_600))
        let predicate = NSPredicate(format: "subsystem == %@", Log.subsystem)
        guard let entries = try? store.getEntries(at: since, matching: predicate) else { return [] }
        let formatter = ISO8601DateFormatter()
        let lines = entries.compactMap { $0 as? OSLogEntryLog }.map { entry in
            "\(formatter.string(from: entry.date)) [\(entry.category)] \(level(entry.level)) \(entry.composedMessage)"
        }
        return Array(lines.suffix(limit))
    }

    private static func level(_ level: OSLogEntryLog.Level) -> String {
        switch level {
        case .error, .fault: "error"
        case .notice: "notice"
        default: "info"
        }
    }

    @MainActor
    static func facts(settings: AppSettings) -> Facts {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = ProcessInfo.processInfo.operatingSystemVersion
        var brand = [CChar](repeating: 0, count: 128)
        var size = brand.count
        let chip = sysctlbyname("machdep.cpu.brand_string", &brand, &size, nil, 0) == 0
            ? String(decoding: brand.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self) : "unknown"
        return Facts(
            version: SightglassVersion.current,
            build: info["CFBundleVersion"] as? String ?? "-",
            commit: info["SightglassCommit"] as? String ?? "-",
            macOS: "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)",
            chip: chip,
            state: [
                ("Performance mode", settings.performanceMode.rawValue),
                ("Menu bar items", settings.enabledModules.map(\.rawValue).joined(separator: ", ")),
                ("Menu bar refresh", "\(settings.menuBarRefresh) s"),
                ("Open at login", String(describing: LoginItem.shared.status)),
                ("Update check", OutboundConnections.shared.isOn(.updateCheck) ? "on" : "off"),
                ("Privileged helper", String(describing: HelperInstaller.shared.status)),
                ("Shortcuts refused", GlobalShortcut.shared.refused.map(\.rawValue).sorted().joined(separator: ", ")),
            ])
    }

    @MainActor
    static func copy(settings: AppSettings) {
        let text = report(facts(settings: settings), log: recentLog())
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        Log.app.notice("Diagnostics copied")
    }
}
