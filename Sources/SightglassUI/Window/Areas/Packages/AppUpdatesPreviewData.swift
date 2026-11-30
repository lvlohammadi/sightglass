import Foundation
import SightglassEngine
import SightglassPackages

/// Fixed update data for renders and tests. Checking returns it; nothing contacts any host.
struct PreviewAppUpdatesChecker: AppUpdatesChecking {
    var report = AppUpdatesPreviewData.report
    func check(sources: Set<UpdateSourceKind>) async -> AppUpdatesReport {
        var r = report
        r.updates = r.updates.filter { sources.contains($0.source) }
        return r
    }
}

enum AppUpdatesPreviewData {
    static let checkedAt = Date(timeIntervalSince1970: 1_796_000_000)

    static let report = AppUpdatesReport(updates: [
        AppUpdate(id: "homebrew:cask:firefox", name: "Firefox", appPath: "/Applications/Firefox.app", bundleID: "org.mozilla.firefox",
                  installed: .measured("160.0"), available: .measured("161.0"), source: .homebrew, sizeBytes: nil,
                  checkedAt: checkedAt, sourceDataDate: checkedAt.addingTimeInterval(-7200), isRunning: true,
                  action: .command(ToolCommand(executable: "/opt/homebrew/bin/brew", arguments: ["upgrade", "--cask", "firefox"],
                                               effect: "Upgrades firefox to 161.0 with Homebrew"))),
        AppUpdate(id: "homebrew:formula:node", name: "node", appPath: nil, bundleID: nil, installed: .measured("26.0.0"),
                  available: .measured("26.1.0"), source: .homebrew, sizeBytes: nil, checkedAt: checkedAt,
                  action: .command(ToolCommand(executable: "/opt/homebrew/bin/brew", arguments: ["upgrade", "node"],
                                               effect: "Upgrades node to 26.1.0 with Homebrew"))),
        AppUpdate(id: "homebrew:cask:some-tool", name: "some-tool", appPath: nil, bundleID: nil,
                  installed: .unavailable("Homebrew lists this cask's version as latest; it is outdated because its download changed"),
                  available: .unavailable("Homebrew lists this cask's version as latest; it is outdated because its download changed"),
                  source: .homebrew, sizeBytes: nil, checkedAt: checkedAt,
                  action: .command(ToolCommand(executable: "/opt/homebrew/bin/brew", arguments: ["upgrade", "--cask", "some-tool"],
                                               effect: "Upgrades some-tool with Homebrew"))),
        AppUpdate(id: "appstore:com.apple.dt.Xcode", name: "Xcode", appPath: "/Applications/Xcode.app", bundleID: "com.apple.dt.Xcode",
                  installed: .measured("27.1"), available: .measured("27.2"), source: .appStore, sizeBytes: 3_119_586_528,
                  checkedAt: checkedAt, action: .open(URL(fileURLWithPath: "/Applications/App Store.app"))),
        AppUpdate(id: "feed:com.googlecode.iterm2", name: "iTerm", appPath: "/Applications/iTerm.app", bundleID: "com.googlecode.iterm2",
                  installed: .measured("3.7.8"), available: .measured("3.7.9"), source: .appFeed, sizeBytes: 31_400_000,
                  checkedAt: checkedAt, action: .openApp(path: "/Applications/iTerm.app")),
        AppUpdate(id: "macos:macOS 27.3", name: "macOS 27.3", appPath: nil, bundleID: nil, installed: .measured("27.2.1"),
                  available: .measured("27.3"), source: .macOS, sizeBytes: 7_475_200_000, checkedAt: checkedAt, action: .openSoftwareUpdate),
    ], sources: UpdateSourceKind.allCases.map { UpdateSourceStatus(source: $0, state: .checked, itemsChecked: 4, checkedAt: checkedAt) },
       checkedAt: checkedAt)

    /// Connections stored in a private suite, with every update source on (or off), so renders never touch real settings.
    @MainActor static func connections(on: Bool) -> OutboundConnections {
        let defaults = UserDefaults(suiteName: "sightglass.preview.updates.\(on)") ?? .standard
        let c = OutboundConnections(defaults: defaults)
        for source in UpdateSourceKind.allCases { c.set(.of(source), on) }
        return c
    }

    @MainActor static func store(on: Bool = true) -> AppUpdatesStore {
        AppUpdatesStore(connections: connections(on: on), checker: PreviewAppUpdatesChecker(),
                        defaults: UserDefaults(suiteName: "sightglass.preview.updates.store") ?? .standard, report: on ? report : nil)
    }
}
