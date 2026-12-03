import Foundation

/// Parsers for each source's real output. Kept apart from the sources so tests can feed recorded output.
public enum UpdateParsers {
    // MARK: Homebrew

    /// One entry of `brew outdated --json=v2`.
    public struct BrewOutdated: Sendable, Equatable {
        /// Formula or cask token.
        public var name: String
        /// True for a cask.
        public var isCask: Bool
        /// Installed versions, oldest first as Homebrew lists them.
        public var installed: [String]
        /// The version Homebrew's index has.
        public var current: String
        /// Pinned formulae are not upgraded by `brew upgrade`.
        public var pinned: Bool
    }

    /// Parses `brew outdated --json=v2`: `{"formulae": [...], "casks": [...]}`, each entry with
    /// `name`, `installed_versions`, `current_version`, `pinned`.
    public static func brewOutdated(_ data: Data) -> [BrewOutdated]? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        var out: [BrewOutdated] = []
        for (key, isCask) in [("formulae", false), ("casks", true)] {
            for entry in object[key] as? [[String: Any]] ?? [] {
                guard let name = entry["name"] as? String, let current = entry["current_version"] as? String else { continue }
                let installed: [String] = (entry["installed_versions"] as? [String])
                    ?? (entry["installed_versions"] as? String).map { [$0] } ?? []
                out.append(BrewOutdated(name: name, isCask: isCask, installed: installed, current: current,
                                        pinned: entry["pinned"] as? Bool ?? false))
            }
        }
        return out
    }

    // MARK: App Store

    /// `mas outdated` lines, `1153157709  Speedtest  (1.29 -> 1.30)`: the newer version by App Store id.
    /// Nil when the output has no line in that form and is not empty (an unknown format).
    public static func masOutdated(_ text: String) -> [Int: String]? {
        var out: [Int: String] = [:]
        var unknown = false
        for raw in text.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            let fields = line.split(separator: " ", maxSplits: 1)
            guard let id = fields.first.flatMap({ Int($0) }), let open = line.lastIndex(of: "("), let close = line.lastIndex(of: ")"),
                  open < close else { unknown = true; continue }
            let versions = line[line.index(after: open)..<close].components(separatedBy: "->")
            guard versions.count == 2 else { unknown = true; continue }
            out[id] = versions[1].trimmingCharacters(in: .whitespaces)
        }
        return out.isEmpty && unknown ? nil : out
    }

    /// One result of the iTunes lookup API.
    public struct StoreApp: Sendable, Equatable {
        /// `bundleId`.
        public var bundleID: String
        /// `version`: the current App Store version.
        public var version: String
        /// `trackId`: the App Store id.
        public var trackID: Int
        /// `trackViewUrl`: the app's page.
        public var pageURL: URL?
        /// `fileSizeBytes`, a string in the API.
        public var sizeBytes: UInt64?
        /// `minimumOsVersion`: the oldest macOS the current version runs on.
        public var minimumSystemVersion: String?
    }

    /// Parses `https://itunes.apple.com/lookup?bundleId=…&entity=macSoftware`: `{"resultCount": n, "results": [...]}`.
    public static func storeLookup(_ data: Data) -> [StoreApp]? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = object["results"] as? [[String: Any]] else { return nil }
        return results.compactMap { r in
            guard let bundle = r["bundleId"] as? String, let version = r["version"] as? String, let id = r["trackId"] as? Int else { return nil }
            let size = (r["fileSizeBytes"] as? String).flatMap(UInt64.init) ?? (r["fileSizeBytes"] as? NSNumber)?.uint64Value
            return StoreApp(bundleID: bundle, version: version, trackID: id,
                            pageURL: (r["trackViewUrl"] as? String).flatMap(URL.init(string:)), sizeBytes: size,
                            minimumSystemVersion: r["minimumOsVersion"] as? String)
        }
    }

    // MARK: Sparkle

    /// One item of a Sparkle appcast.
    public struct AppcastItem: Sendable, Equatable {
        /// `sparkle:version`: the build Sparkle compares with `CFBundleVersion`.
        public var version: String?
        /// `sparkle:shortVersionString`: the version shown to people.
        public var shortVersion: String?
        /// `sparkle:minimumSystemVersion`.
        public var minimumSystemVersion: String?
        /// The enclosure's `length` in bytes.
        public var length: UInt64?
        /// `sparkle:channel`: items on a channel (beta…) are offered only to those who opt in.
        public var channel: String?
    }

    /// Parses an appcast (RSS 2.0 with the Sparkle namespace). Version attributes may sit on the
    /// `enclosure` or be elements inside the `item`; both are read.
    public static func appcast(_ data: Data) -> [AppcastItem]? {
        let delegate = AppcastDelegate()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = false
        parser.delegate = delegate
        guard parser.parse() else { return nil }
        return delegate.items
    }

    /// The newest item an update check offers: not on a channel, runnable on `systemVersion`, newest by build then version.
    public static func newestOffered(_ items: [AppcastItem], systemVersion: String) -> AppcastItem? {
        items.filter { item in
            item.channel == nil && (item.version != nil || item.shortVersion != nil)
                && (item.minimumSystemVersion.map { AppVersion.compare($0, systemVersion) != .orderedDescending } ?? true)
        }.max { a, b in
            let order = AppVersion.compare(a.version ?? a.shortVersion ?? "", b.version ?? b.shortVersion ?? "")
            return order == .orderedAscending
        }
    }

    private final class AppcastDelegate: NSObject, XMLParserDelegate {
        var items: [AppcastItem] = []
        private var current: AppcastItem?
        private var text = ""
        /// True inside `sparkle:deltas`: its enclosures are patches from older builds, not the download.
        private var inDeltas = false

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                    attributes: [String: String] = [:]) {
            text = ""
            switch name {
            case "item":
                current = AppcastItem()
                inDeltas = false
            case "sparkle:deltas": inDeltas = true
            case "enclosure":
                guard current != nil, !inDeltas else { return }
                if let v = attributes["sparkle:version"] { current?.version = v }
                if let v = attributes["sparkle:shortVersionString"] { current?.shortVersion = v }
                if let v = attributes["sparkle:minimumSystemVersion"] { current?.minimumSystemVersion = v }
                if let v = attributes["length"].flatMap(UInt64.init), v > 0 { current?.length = v }
            default: break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            switch name {
            case "item":
                if let item = current { items.append(item) }
                current = nil
            case "sparkle:deltas": inDeltas = false
            case "sparkle:version" where !value.isEmpty: current?.version = value
            case "sparkle:shortVersionString" where !value.isEmpty: current?.shortVersion = value
            case "sparkle:minimumSystemVersion" where !value.isEmpty: current?.minimumSystemVersion = value
            case "sparkle:channel" where !value.isEmpty: current?.channel = value
            default: break
            }
            text = ""
        }
    }

    // MARK: softwareupdate

    /// One entry of `softwareupdate --list`.
    public struct SystemUpdate: Sendable, Equatable {
        /// `Label`: what `softwareupdate --install` takes.
        public var label: String
        /// `Title`.
        public var title: String
        /// `Version`.
        public var version: String?
        /// `Size`, given in KiB.
        public var sizeBytes: UInt64?
        /// True when it restarts the Mac (`Action: restart`).
        public var restarts: Bool
    }

    /// Parses `softwareupdate --list` output: `* Label: …` lines, each followed by a tab-indented
    /// `Title: …, Version: …, Size: …KiB, Recommended: …, Action: …,` line.
    public static func softwareUpdate(_ text: String) -> [SystemUpdate] {
        var out: [SystemUpdate] = []
        var label: String?
        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("* Label:") {
                label = line.dropFirst("* Label:".count).trimmingCharacters(in: .whitespaces)
            } else if let current = label, line.hasPrefix("Title:") {
                var fields: [String: String] = [:]
                for part in line.split(separator: ",") {
                    let pair = part.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                    if pair.count == 2 { fields[pair[0]] = pair[1] }
                }
                let size = fields["Size"].flatMap { s -> UInt64? in
                    let digits = s.prefix { $0.isNumber }
                    guard let n = UInt64(digits) else { return nil }
                    return s.hasSuffix("KiB") || s.hasSuffix("K") ? n * 1024 : n
                }
                out.append(SystemUpdate(label: current, title: fields["Title"] ?? current, version: fields["Version"],
                                        sizeBytes: size, restarts: fields["Action"]?.lowercased() == "restart"))
                label = nil
            }
        }
        return out
    }
}
