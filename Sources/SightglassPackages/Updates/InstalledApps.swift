import Foundation
import SightglassEngine

/// An app bundle found in an Applications folder, with what its Info.plist says about updating.
public struct InstalledApp: Sendable, Codable, Equatable {
    /// Bundle path.
    public var path: String
    /// Display name (bundle name without `.app`).
    public var name: String
    /// `CFBundleIdentifier`.
    public var bundleID: String?
    /// `CFBundleShortVersionString`.
    public var shortVersion: String?
    /// `CFBundleVersion` (the build).
    public var build: String?
    /// `SUFeedURL`: the app's own Sparkle update feed.
    public var feedURL: URL?
    /// True when the bundle carries a Mac App Store receipt.
    public var fromAppStore: Bool

    /// Creates a record.
    public init(path: String, name: String, bundleID: String?, shortVersion: String?, build: String?, feedURL: URL?, fromAppStore: Bool) {
        self.path = path
        self.name = name
        self.bundleID = bundleID
        self.shortVersion = shortVersion
        self.build = build
        self.feedURL = feedURL
        self.fromAppStore = fromAppStore
    }
}

/// Reads app bundles from Applications folders. Only Info.plist files and receipt presence are read.
public enum InstalledApps {
    /// The folders read on this Mac: `/Applications`, its `Utilities`, and `~/Applications`.
    public static func defaultFolders(home: String = NSHomeDirectory()) -> [String] {
        ["/Applications", "/Applications/Utilities", home + "/Applications"]
    }

    /// Every `.app` directly inside `folders` (and one level of plain subfolders, like /Applications/Google Chrome).
    public static func scan(_ folders: [String]) -> [InstalledApp] {
        var seen = Set<String>()
        var out: [InstalledApp] = []
        for folder in folders {
            for name in ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).sorted() {
                let path = folder + "/" + name
                if name.hasSuffix(".app") {
                    if seen.insert(path).inserted, let app = read(path) { out.append(app) }
                } else if !name.hasPrefix("."), name != "Utilities", isPlainFolder(path) {
                    for inner in ((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []).sorted() where inner.hasSuffix(".app") {
                        let innerPath = path + "/" + inner
                        if seen.insert(innerPath).inserted, let app = read(innerPath) { out.append(app) }
                    }
                }
            }
        }
        return out
    }

    /// One bundle's record, or nil when it has no readable Info.plist.
    public static func read(_ path: String) -> InstalledApp? {
        guard let info = NSDictionary(contentsOfFile: path + "/Contents/Info.plist") as? [String: Any] else { return nil }
        let feed = (info["SUFeedURL"] as? String).flatMap { URL(string: $0.trimmingCharacters(in: .whitespaces)) }
            .flatMap { $0.scheme == "https" || $0.scheme == "http" ? $0 : nil }
        let name = (info["CFBundleDisplayName"] as? String) ?? (info["CFBundleName"] as? String)
            ?? ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        return InstalledApp(path: path, name: name, bundleID: info["CFBundleIdentifier"] as? String,
                            shortVersion: info["CFBundleShortVersionString"] as? String, build: info["CFBundleVersion"] as? String,
                            feedURL: feed, fromAppStore: FileManager.default.fileExists(atPath: path + "/Contents/_MASReceipt/receipt"))
    }

    private static func isPlainFolder(_ path: String) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
            && !path.hasSuffix(".app") && !path.hasSuffix(".bundle")
    }
}

/// Fetches a URL. The system implementation uses an ephemeral session (no cookies, no cache), a
/// short timeout and low priority. Tests pass recorded responses.
public protocol HTTPFetching: Sendable {
    /// The body and status of a GET request.
    func get(_ url: URL) async throws -> (Data, Int)
}

/// Real requests.
public struct SystemHTTPFetcher: HTTPFetching {
    private let session: URLSession

    /// Creates a fetcher with a 20-second timeout.
    public init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.networkServiceType = .background
        config.httpAdditionalHeaders = ["User-Agent": "Sightglass/\(SightglassVersion.current) (update check)"]
        session = URLSession(configuration: config)
    }

    public func get(_ url: URL) async throws -> (Data, Int) {
        let (data, response) = try await session.data(from: url)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }
}

