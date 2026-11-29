import Foundation
import SightglassEngine

/// Claude Code's plan limits, as it hands them to a status-line command.
///
/// Claude Code has no command that prints the plan's usage non-interactively; `/usage` in
/// `-p` mode prints only the session's cost. Its documented machine-readable source is the
/// JSON it writes to a status-line command's standard input after each response:
/// `rate_limits.five_hour` and `.seven_day`, each `used_percentage` (0–100) and `resets_at`
/// (Unix seconds), for Pro, Max and Ultra subscribers. `sightglass ai statusline` is such a
/// command: it keeps only those two windows, in Sightglass's own folder, and prints a short line.
public enum ClaudeStatusLine {
    /// Where the relay keeps the latest windows.
    public static func defaultFile(home: String = NSHomeDirectory()) -> String {
        home + "/Library/Application Support/Sightglass/claude-rate-limits.json"
    }

    /// One window as Claude Code reported it.
    public struct Window: Sendable, Codable, Equatable {
        /// "five_hour" or "seven_day".
        public var key: String
        /// 0…100.
        public var usedPercentage: Double
        /// When it resets.
        public var resetsAt: Date?
    }

    /// What the relay file holds.
    public struct Record: Sendable, Codable, Equatable {
        /// When Claude Code handed these over.
        public var writtenAt: Date
        /// Claude Code's version.
        public var version: String?
        /// The windows present in that payload.
        public var windows: [Window]
    }

    /// The windows in a status-line payload; nil when it has none (before the session's first
    /// response, or not a subscriber). Every other field of the payload is ignored.
    public static func windows(fromPayload data: Data) -> (version: String?, windows: [Window])? {
        struct Payload: Decodable { var version: String?; var rate_limits: Limits? }
        struct Limits: Decodable { var five_hour: W?; var seven_day: W? }
        struct W: Decodable {
            var used_percentage: Double?
            var resets_at: Double?
            enum CodingKeys: String, CodingKey { case used_percentage, resets_at }
            // A field of the wrong type drops that field, not the whole payload.
            init(from decoder: any Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                used_percentage = try? c.decodeIfPresent(Double.self, forKey: .used_percentage)
                resets_at = try? c.decodeIfPresent(Double.self, forKey: .resets_at)
            }
        }
        guard let p = try? JSONDecoder().decode(Payload.self, from: data), let l = p.rate_limits else { return nil }
        var out: [Window] = []
        for (key, w) in [("five_hour", l.five_hour), ("seven_day", l.seven_day)] {
            guard let w, let used = w.used_percentage, used >= 0 else { continue }
            out.append(Window(key: key, usedPercentage: used, resetsAt: w.resets_at.map { Date(timeIntervalSince1970: $0) }))
        }
        return out.isEmpty ? nil : (p.version, out)
    }

    /// Handles one status-line run: records the windows (atomically, owner-only) and returns the
    /// line to print. A payload without windows leaves the last record in place.
    public static func relay(payload: Data, file: String = defaultFile(), now: Date = Date()) -> String {
        guard let found = windows(fromPayload: payload) else { return "" }
        let record = Record(writtenAt: now, version: found.version, windows: found.windows)
        let folder = (file as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        if let data = try? JSONOutput.encoder().encode(record) {
            let tmp = file + ".tmp"
            if FileManager.default.createFile(atPath: tmp, contents: data, attributes: [.posixPermissions: 0o600]) {
                _ = rename(tmp, file)
            }
        }
        return found.windows.map { w in
            let label = w.key == "five_hour" ? "5h" : "7d"
            return "\(label) \(Format.percent(w.usedPercentage / 100))%"
        }.joined(separator: " · ")
    }

    /// Reads the relay file; nil when it does not exist or cannot be read.
    public static func read(file: String = defaultFile()) -> Record? {
        guard let data = FileManager.default.contents(atPath: file), data.count < 1 << 16 else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { d in
            let text = try d.singleValueContainer().decode(String.self)
            guard let date = JSONOutput.date(text) else { throw SourceError("bad date") }
            return date
        }
        return try? decoder.decode(Record.self, from: data)
    }
}

/// Connects `sightglass ai statusline` to Claude Code's `statusLine` setting, only when asked.
///
/// It never replaces a status line the owner already has, and removes only its own.
public struct ClaudeStatusLineHook: Sendable {
    /// Whether the hook is in place.
    public enum State: Sendable, Equatable {
        /// No status line is configured.
        case off
        /// Sightglass's relay is the status line.
        case on
        /// Another status line is configured; Sightglass leaves it alone.
        case taken
        /// The settings file could not be read as JSON.
        case unreadable
    }

    /// `~/.claude/settings.json`.
    public let settingsFile: String
    /// The command Claude Code runs, such as `"/Applications/Sightglass.app/Contents/Helpers/sightglass" ai statusline`.
    public let command: String

    /// A hook for `settingsFile`.
    public init(settingsFile: String = NSHomeDirectory() + "/.claude/settings.json", command: String) {
        self.settingsFile = settingsFile; self.command = command
    }

    /// The command for a `sightglass` executable at `path`.
    public static func command(forExecutable path: String) -> String { "\"\(path)\" ai statusline" }

    private func load() -> [String: Any]? {
        guard let data = FileManager.default.contents(atPath: settingsFile) else { return [:] }
        if data.isEmpty { return [:] }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    /// The current state.
    public var state: State {
        guard let settings = load() else { return .unreadable }
        guard let line = settings["statusLine"], !(line is NSNull) else { return .off }
        if let dict = line as? [String: Any], dict["command"] as? String == command { return .on }
        return .taken
    }

    /// Adds the relay as the status line; refuses when another one is set.
    public func install() throws {
        guard var settings = load() else { throw SourceError("~/.claude/settings.json is not valid JSON") }
        if let line = settings["statusLine"], !(line is NSNull) {
            if (line as? [String: Any])?["command"] as? String == command { return }
            throw SourceError("Claude Code already has a status line")
        }
        settings["statusLine"] = ["type": "command", "command": command]
        try write(settings)
    }

    /// Removes the relay; leaves any other status line alone.
    public func uninstall() throws {
        guard var settings = load(), (settings["statusLine"] as? [String: Any])?["command"] as? String == command else { return }
        settings.removeValue(forKey: "statusLine")
        try write(settings)
    }

    private func write(_ settings: [String: Any]) throws {
        let data = try JSONSerialization.data(withJSONObject: settings, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try FileManager.default.createDirectory(atPath: (settingsFile as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try data.write(to: URL(fileURLWithPath: settingsFile), options: .atomic)
    }
}
