import Foundation
import SightglassEngine

/// Where an update comes from. Each source is switched on separately, and each says which hosts it contacts.
public enum UpdateSourceKind: String, Sendable, Codable, CaseIterable, Comparable {
    /// Homebrew formulae and casks, compared against Homebrew's own local index.
    case homebrew
    /// Mac App Store apps, looked up by bundle identifier.
    case appStore
    /// Apps that publish their own update feed (Sparkle `SUFeedURL`).
    case appFeed
    /// macOS and Apple software updates, through `softwareupdate`.
    case macOS

    /// Name for display.
    public var displayName: String {
        switch self {
        case .homebrew: "Homebrew"
        case .appStore: "App Store"
        case .appFeed: "App's own feed"
        case .macOS: "macOS"
        }
    }

    /// The hosts a check contacts, and what is sent to them.
    public var hostsContacted: String {
        switch self {
        case .homebrew: "formulae.brew.sh, by Homebrew itself: `brew outdated` refreshes Homebrew's whole index when it is older than Homebrew's own interval (450 s by default). Nothing about your installed packages is sent."
        case .appStore: "itunes.apple.com, one lookup per App Store app with its bundle identifier only (for example com.example.App), at most 20 a minute."
        case .appFeed: "Each app's own feed address from its Info.plist (for example iterm2.com), one request per app, with nothing about you but the request itself."
        case .macOS: "Apple's software update servers, through macOS's own `softwareupdate --list`; Sightglass sends nothing itself."
        }
    }


    public static func < (a: UpdateSourceKind, b: UpdateSourceKind) -> Bool {
        (allCases.firstIndex(of: a) ?? 0) < (allCases.firstIndex(of: b) ?? 0)
    }
}

/// How an update is installed. Every action is the source's own mechanism and runs only on a click.
public enum UpdateAction: Sendable, Codable, Equatable {
    /// Run a tool's own command (`brew upgrade --cask x`, `mas upgrade 123`), shown in full first.
    case command(ToolCommand)
    /// Open a page (the app's App Store page).
    case open(URL)
    /// Open the app, whose own updater offers the update.
    case openApp(path: String)
    /// Open Software Update in System Settings.
    case openSoftwareUpdate

    /// What the action does, in one line, for the confirmation.
    public var preview: String {
        switch self {
        case .command(let c): c.displayString
        case .open(let url): "Open \(url.absoluteString)"
        case .openApp(let path): "Open \(path); its own updater offers the update"
        case .openSoftwareUpdate: "Open System Settings › General › Software Update"
        }
    }
}

/// One installed app or package with a newer version available.
public struct AppUpdate: Sendable, Codable, Equatable, Identifiable {
    /// Stable identifier: source plus name or bundle id.
    public var id: String
    /// Name for display.
    public var name: String
    /// The app bundle, when the item is an app (for its icon and the running check).
    public var appPath: String?
    /// Bundle identifier, when known.
    public var bundleID: String?
    /// Installed version; unavailable with a reason when it could not be read.
    public var installed: Reading<String>
    /// Available version.
    public var available: Reading<String>
    /// Where the update comes from.
    public var source: UpdateSourceKind
    /// Download size in bytes, when the source says.
    public var sizeBytes: UInt64?
    /// When this source was checked.
    public var checkedAt: Date
    /// How old the source's own data is, when it is older than the check (Homebrew's index, macOS's last scan).
    public var sourceDataDate: Date?
    /// True when the app is running now; it is flagged before updating.
    public var isRunning: Bool
    /// How to install it.
    public var action: UpdateAction

    /// Creates an update.
    public init(id: String, name: String, appPath: String?, bundleID: String?, installed: Reading<String>, available: Reading<String>,
                source: UpdateSourceKind, sizeBytes: UInt64?, checkedAt: Date, sourceDataDate: Date? = nil, isRunning: Bool = false,
                action: UpdateAction) {
        self.id = id
        self.name = name
        self.appPath = appPath
        self.bundleID = bundleID
        self.installed = installed
        self.available = available
        self.source = source
        self.sizeBytes = sizeBytes
        self.checkedAt = checkedAt
        self.sourceDataDate = sourceDataDate
        self.isRunning = isRunning
        self.action = action
    }
}

/// How one source's check went.
public struct UpdateSourceStatus: Sendable, Codable, Equatable {
    /// The source.
    public var source: UpdateSourceKind
    /// Checked, skipped or failed, with the reason.
    public var state: State
    /// Items the source looked at (apps with a feed, App Store apps, outdated entries).
    public var itemsChecked: Int
    /// When it ran.
    public var checkedAt: Date?

    /// The outcome.
    public enum State: Sendable, Codable, Equatable {
        /// Checked.
        case checked
        /// Not checked; the reason is shown (switched off, tool missing, needs a network check).
        case skipped(String)
        /// The check failed; the reason is shown.
        case failed(String)
    }

    /// Creates a status.
    public init(source: UpdateSourceKind, state: State, itemsChecked: Int, checkedAt: Date?) {
        self.source = source
        self.state = state
        self.itemsChecked = itemsChecked
        self.checkedAt = checkedAt
    }
}

/// The result of a check across sources.
public struct AppUpdatesReport: Sendable, Codable, Equatable {
    /// Updates found, by source then name.
    public var updates: [AppUpdate]
    /// One status per source, in source order.
    public var sources: [UpdateSourceStatus]
    /// When the check finished.
    public var checkedAt: Date

    /// Creates a report.
    public init(updates: [AppUpdate], sources: [UpdateSourceStatus], checkedAt: Date) {
        self.updates = updates
        self.sources = sources
        self.checkedAt = checkedAt
    }
}
