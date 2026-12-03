import Foundation
import SightglassEngine
import Synchronization
import Testing
@testable import SightglassPackages

/// Answers requests from a table of recorded bodies, keyed by a substring of the URL. Never touches the network.
final class FakeFetcher: HTTPFetching, @unchecked Sendable {
    private let lock = Mutex<[URL]>([])
    let bodies: [(String, String)]
    init(_ bodies: [(String, String)]) { self.bodies = bodies }
    var requested: [URL] { lock.withLock { $0 } }
    func get(_ url: URL) async throws -> (Data, Int) {
        lock.withLock { $0.append(url) }
        guard let body = bodies.first(where: { url.absoluteString.contains($0.0) })?.1 else { return (Data(), 404) }
        return (Data(body.utf8), 200)
    }
}

@Suite("Version comparison")
struct AppVersionTests {
    @Test("Newer, older and equal", arguments: [
        ("2.10", "2.9", ComparisonResult.orderedDescending),
        ("1.0", "1.0.0", .orderedSame),
        ("1.0.1", "1.0", .orderedDescending),
        ("1.0", "1.0b2", .orderedDescending),
        ("1.0b3", "1.0b2", .orderedDescending),
        ("1.2b", "1.2", .orderedDescending),
        ("1.2a", "1.2", .orderedDescending),
        ("1.2b", "1.2a", .orderedDescending),
        ("1.2b", "1.2b3", .orderedDescending),
        ("1.2a1", "1.2", .orderedAscending),
        ("1.2 b 3", "1.2", .orderedAscending),
        ("1.0rc1", "1.0beta9", .orderedDescending),
        ("1.0-beta.2", "1.0", .orderedAscending),
        ("v2.1", "2.1", .orderedSame),
        ("1.92.0_1", "1.89.0", .orderedDescending),
        ("1.2.3_1", "1.2.3", .orderedDescending),
        ("2026-11-05", "2026-08-13", .orderedDescending),
        ("2026.11.11", "2026.11.4", .orderedDescending),
        ("1.2.3,456", "1.2.3,455", .orderedDescending),
        ("1.2.3,100", "1.2.2,999", .orderedDescending),
        ("1.2 (456)", "1.2 (457)", .orderedAscending),
        ("13.3.0", "13.2.0", .orderedDescending),
        ("2611051059", "2611000490", .orderedDescending),
    ])
    func order(a: String, b: String, expected: ComparisonResult) {
        #expect(AppVersion.compare(a, b) == expected)
        // The comparison is antisymmetric.
        let reverse: ComparisonResult = switch expected {
        case .orderedAscending: .orderedDescending
        case .orderedDescending: .orderedAscending
        case .orderedSame: .orderedSame
        }
        #expect(AppVersion.compare(b, a) == reverse)
    }

    @Test("A downgrade, an equal version or a non-version is never an update")
    func neverDowngrade() {
        #expect(!AppVersion.isNewer("1.2", than: "1.3"))
        #expect(!AppVersion.isNewer("1.3", than: "1.3.0"))
        #expect(!AppVersion.isNewer("latest", than: "1.0"))
        #expect(AppVersion.compare("latest", "latest") == nil)
        #expect(!AppVersion.isNewer("", than: "1.0"))
    }
}

@Suite("Each source's real output shape")
struct UpdateParserTests {
    @Test("brew outdated --json=v2")
    func brew() throws {
        let json = """
        {"formulae":[{"name":"ada-url","installed_versions":["3.4.4"],"current_version":"4.1.1","pinned":false,"pinned_version":null},
                     {"name":"node","installed_versions":["26.0.0"],"current_version":"26.1.0","pinned":true,"pinned_version":"26.0.0"}],
         "casks":[{"name":"firefox","installed_versions":["160.0"],"current_version":"161.0","pinned":false,"pinned_version":null}]}
        """
        let entries = try #require(UpdateParsers.brewOutdated(Data(json.utf8)))
        #expect(entries.count == 3)
        #expect(entries[0] == UpdateParsers.BrewOutdated(name: "ada-url", isCask: false, installed: ["3.4.4"], current: "4.1.1", pinned: false))
        #expect(entries[1].pinned)
        #expect(entries[2].isCask && entries[2].name == "firefox")
        #expect(UpdateParsers.brewOutdated(Data("not json".utf8)) == nil)
    }

    @Test("iTunes lookup by bundle id")
    func store() throws {
        let json = """
        {"resultCount":1,"results":[{"kind":"mac-software","bundleId":"com.apple.dt.Xcode","version":"27.2","trackId":497799835,
         "trackViewUrl":"https://apps.apple.com/us/app/xcode/id497799835?mt=12&uo=4","fileSizeBytes":"3119586528","minimumOsVersion":"26.6"}]}
        """
        let apps = try #require(UpdateParsers.storeLookup(Data(json.utf8)))
        #expect(apps == [UpdateParsers.StoreApp(bundleID: "com.apple.dt.Xcode", version: "27.2", trackID: 497799835,
                                                 pageURL: URL(string: "https://apps.apple.com/us/app/xcode/id497799835?mt=12&uo=4"),
                                                 sizeBytes: 3_119_586_528, minimumSystemVersion: "26.6")])
        #expect(UpdateParsers.storeLookup(Data(#"{"resultCount":0,"results":[]}"#.utf8)) == [])
    }

    @Test("Sparkle appcast: attributes, elements, channels, minimum system")
    func appcast() throws {
        let xml = """
        <?xml version="1.0" encoding="utf-8"?>
        <rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
          <channel>
            <item><title>3.7.9</title>
              <enclosure url="https://example.com/a.zip" length="31400000" type="application/octet-stream"
                sparkle:version="3.7.9" sparkle:shortVersionString="3.7.9" sparkle:edSignature="x"/>
            </item>
            <item><title>3.8.0 beta</title><sparkle:channel>beta</sparkle:channel>
              <sparkle:version>3.8.0b1</sparkle:version><enclosure url="https://example.com/b.zip" length="1"/></item>
            <item><title>4.0</title><sparkle:version>400</sparkle:version><sparkle:shortVersionString>4.0</sparkle:shortVersionString>
              <sparkle:minimumSystemVersion>99.0</sparkle:minimumSystemVersion><enclosure url="https://example.com/c.zip" length="2"/></item>
          </channel>
        </rss>
        """
        let items = try #require(UpdateParsers.appcast(Data(xml.utf8)))
        #expect(items.count == 3)
        #expect(items[0].version == "3.7.9" && items[0].length == 31_400_000)
        #expect(items[1].channel == "beta")
        #expect(items[2].minimumSystemVersion == "99.0")
        // The beta is on a channel and 4.0 needs a newer macOS: 3.7.9 is what Sparkle would offer.
        #expect(UpdateParsers.newestOffered(items, systemVersion: "27.2.1")?.version == "3.7.9")
        #expect(UpdateParsers.appcast(Data("<rss><channel><item>".utf8)) == nil)
    }

    @Test("Sparkle appcast: the size is the full download's, not a delta patch's")
    func appcastDeltas() throws {
        let xml = """
        <?xml version="1.0" encoding="utf-8"?>
        <rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
          <channel>
            <item><title>2.1</title>
              <enclosure url="https://example.com/full.zip" length="50000000" sparkle:version="210" sparkle:shortVersionString="2.1"/>
              <sparkle:deltas>
                <enclosure url="https://example.com/200-210.delta" length="3000000" sparkle:version="210" sparkle:deltaFrom="200"/>
                <enclosure url="https://example.com/190-210.delta" length="7000000" sparkle:version="210" sparkle:deltaFrom="190"/>
              </sparkle:deltas>
            </item>
            <item><title>2.0</title>
              <enclosure url="https://example.com/old.zip" length="48000000" sparkle:version="200" sparkle:shortVersionString="2.0"/>
            </item>
          </channel>
        </rss>
        """
        let items = try #require(UpdateParsers.appcast(Data(xml.utf8)))
        #expect(items.map(\.length) == [50_000_000, 48_000_000])
        #expect(items.map(\.version) == ["210", "200"])
    }

    @Test("softwareupdate --list")
    func softwareUpdate() {
        let text = """
        Software Update Tool

        Finding available software
        Software Update found the following new or updated software:
        * Label: macOS Tahoe 27.3-26D50
        \tTitle: macOS Tahoe 27.3, Version: 27.3, Size: 7300000KiB, Recommended: YES, Action: restart,
        * Label: XProtectPayloads_10_15-157
        \tTitle: XProtectPayloads, Version: 157, Size: 23593KiB, Recommended: YES,
        """
        let entries = UpdateParsers.softwareUpdate(text)
        #expect(entries == [
            UpdateParsers.SystemUpdate(label: "macOS Tahoe 27.3-26D50", title: "macOS Tahoe 27.3", version: "27.3",
                                       sizeBytes: 7_300_000 * 1024, restarts: true),
            UpdateParsers.SystemUpdate(label: "XProtectPayloads_10_15-157", title: "XProtectPayloads", version: "157",
                                       sizeBytes: 23_593 * 1024, restarts: false),
        ])
        #expect(UpdateParsers.softwareUpdate("Software Update Tool\n\nNo new software available.\n").isEmpty)
    }
}

/// A fake Mac with apps from each source.
func updatesMachine(_ f: Fixture, brewJSON: String? = nil, softwareUpdate: String? = nil, withMas: Bool = false,
                    masOutdated: String? = nil, running: [String] = []) -> MachineEnvironment {
    func app(_ name: String, bundle: String, short: String, build: String, feed: String? = nil, store: Bool = false) {
        var info: [String: Any] = ["CFBundleIdentifier": bundle, "CFBundleShortVersionString": short, "CFBundleVersion": build, "CFBundleName": name]
        if let feed { info["SUFeedURL"] = feed }
        f.dir("apps/\(name).app/Contents")
        NSDictionary(dictionary: info).write(toFile: f.path("apps/\(name).app/Contents/Info.plist"), atomically: true)
        if store { f.file("apps/\(name).app/Contents/_MASReceipt/receipt", text: "r") }
    }
    app("Firefox", bundle: "org.mozilla.firefox", short: "160.0", build: "16000", feed: "https://example.com/firefox.xml")
    app("iTerm", bundle: "com.googlecode.iterm2", short: "3.7.8", build: "3.7.8", feed: "https://iterm.example/appcast.xml")
    app("Maccy", bundle: "org.p0deje.Maccy", short: "2.8.0", build: "62", feed: "https://maccy.example/appcast.xml")
    app("Broken Feed", bundle: "com.example.broken", short: "1.0", build: "1", feed: "https://broken.example/appcast.xml")
    app("Xcode", bundle: "com.apple.dt.Xcode", short: "27.1", build: "25300", store: true)
    app("Speedy", bundle: "com.example.speedy", short: "1.30", build: "36", store: true)
    app("Future", bundle: "com.example.future", short: "1.0", build: "1", store: true)
    f.file("sys/opt/homebrew/bin/brew", text: "", executable: true)
    if withMas { f.file("sys/opt/homebrew/bin/mas", text: "", executable: true) }
    f.file("sys/usr/sbin/softwareupdate", text: "", executable: true)
    var answers: [String: CommandResult] = [:]
    if let brewJSON { answers["brew outdated --json=v2 --greedy"] = CommandResult(status: 0, output: brewJSON) }
    if let softwareUpdate { answers["softwareupdate --list"] = CommandResult(status: 0, output: softwareUpdate) }
    if let masOutdated { answers["mas outdated"] = CommandResult(status: 0, output: masOutdated) }
    let processes = running.map { ProcessEntry(pid: 4, name: $0, executablePath: f.path("apps/\($0).app/Contents/MacOS/\($0)"),
                                               arguments: [], workingDirectory: nil, startedAt: nil) }
    return f.environment(runner: FakeRunner(answers), processes: processes)
}

@Suite("Checking each source")
struct AppUpdatesCheckerTests {
    static let brewJSON = """
    {"formulae":[{"name":"ada-url","installed_versions":["3.4.4"],"current_version":"4.1.1","pinned":false},
                 {"name":"pinned-one","installed_versions":["1.0"],"current_version":"2.0","pinned":true},
                 {"name":"odd","installed_versions":["2.0"],"current_version":"1.9","pinned":false}],
     "casks":[{"name":"firefox","installed_versions":["160.0"],"current_version":"161.0","pinned":false},
              {"name":"some-tool","installed_versions":["latest"],"current_version":"latest","pinned":false}]}
    """
    static let feedFirefox = #"<rss xmlns:sparkle="s"><channel><item><enclosure sparkle:version="16100" sparkle:shortVersionString="161.0" length="9"/></item></channel></rss>"#
    static let feedITerm = #"<rss xmlns:sparkle="s"><channel><item><enclosure sparkle:version="3.7.9" sparkle:shortVersionString="3.7.9" length="31400000"/></item></channel></rss>"#
    // Maccy's feed still lists the version installed: no update.
    static let feedMaccy = #"<rss xmlns:sparkle="s"><channel><item><enclosure sparkle:version="62" sparkle:shortVersionString="2.8.0" length="1"/></item></channel></rss>"#
    static let lookups: [(String, String)] = [
        ("bundleId=com.apple.dt.Xcode", #"{"resultCount":1,"results":[{"bundleId":"com.apple.dt.Xcode","version":"27.2","trackId":497799835,"fileSizeBytes":"3119586528","minimumOsVersion":"26.6"}]}"#),
        // The App Store lags behind the installed version: never offered as an update.
        ("bundleId=com.example.speedy", #"{"resultCount":1,"results":[{"bundleId":"com.example.speedy","version":"1.29","trackId":1,"minimumOsVersion":"10.0"}]}"#),
        // Needs a macOS newer than this one.
        ("bundleId=com.example.future", #"{"resultCount":1,"results":[{"bundleId":"com.example.future","version":"2.0","trackId":2,"minimumOsVersion":"99.0"}]}"#),
    ]

    func checker(_ f: Fixture, env: MachineEnvironment, fetcher: FakeFetcher) -> AppUpdatesChecker {
        var c = AppUpdatesChecker(environment: env, fetcher: fetcher, appFolders: [f.path("apps")], systemVersion: "27.2.1",
                                  now: { Date(timeIntervalSince1970: 1_800_000_000) })
        c.storeLookupSpacing = .zero
        return c
    }

    @Test("Homebrew: outdated entries become updates; pinned, downgrades and equal versions do not")
    func homebrew() async {
        let f = Fixture()
        let env = updatesMachine(f, brewJSON: Self.brewJSON, running: ["Firefox"])
        let report = await checker(f, env: env, fetcher: FakeFetcher([])).check(sources: [.homebrew])
        #expect(report.updates.map(\.id) == ["homebrew:formula:ada-url", "homebrew:cask:firefox", "homebrew:cask:some-tool"])
        let firefox = report.updates[1]
        #expect(firefox.appPath == f.path("apps/Firefox.app"), "a cask is matched to its app for the icon and the running check")
        #expect(firefox.isRunning)
        #expect(firefox.action == .command(ToolCommand(executable: f.path("sys/opt/homebrew/bin/brew"), arguments: ["upgrade", "--cask", "firefox"],
                                                       effect: "Upgrades firefox to 161.0 with Homebrew")))
        let latest = report.updates[2]
        #expect(latest.installed.value == nil && latest.available.value == nil, "a :latest cask has no version to show, only a reason")
        #expect(report.sources.first?.state == .checked)
    }

    @Test("Homebrew missing: skipped with the reason, nothing run")
    func noHomebrew() async {
        let f = Fixture()
        let runner = FakeRunner()
        let env = f.environment(runner: runner)
        let report = await AppUpdatesChecker(environment: env, fetcher: FakeFetcher([]), appFolders: [f.path("apps")]).check(sources: [.homebrew])
        #expect(report.sources.first?.state == .skipped("Homebrew is not installed"))
        #expect(runner.calls.isEmpty)
    }

    @Test("App Store: newer versions only, minimum macOS respected, bundle id is all that is sent")
    func appStore() async {
        let f = Fixture()
        let fetcher = FakeFetcher(Self.lookups)
        let report = await checker(f, env: updatesMachine(f), fetcher: fetcher).check(sources: [.appStore])
        #expect(report.updates.map(\.name) == ["Xcode"])
        let xcode = report.updates[0]
        #expect(xcode.installed == .measured("27.1") && xcode.available == .measured("27.2"))
        #expect(xcode.sizeBytes == 3_119_586_528)
        #expect(xcode.action == .open(URL(string: "macappstore://apps.apple.com/app/id497799835")!))
        #expect(fetcher.requested.count == 3)
        for url in fetcher.requested {
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.map(\.name).sorted()
            #expect(url.host == "itunes.apple.com")
            #expect(items == ["bundleId", "entity"])
        }
    }

    @Test("App Store with mas installed: the update is `mas upgrade <id>`")
    func appStoreMas() async {
        let f = Fixture()
        let report = await checker(f, env: updatesMachine(f, withMas: true), fetcher: FakeFetcher(Self.lookups)).check(sources: [.appStore])
        #expect(report.updates.first?.action == .command(ToolCommand(executable: f.path("sys/opt/homebrew/bin/mas"), arguments: ["upgrade", "497799835"],
                                                                     effect: "Updates Xcode through the App Store")))
    }

    @Test("App Store with mas: mas outdated decides; an update only the lookup sees is not listed")
    func appStoreMasDecides() async {
        let f = Fixture()
        // Live mas 7.0.0 output format. Speedy: the account's storefront has 1.31 though the lookup says 1.29.
        let env = updatesMachine(f, withMas: true, masOutdated: "1  Speedy  (1.30 -> 1.31)\n")
        let report = await checker(f, env: env, fetcher: FakeFetcher(Self.lookups)).check(sources: [.appStore])
        #expect(report.updates.map(\.name) == ["Speedy"])                 // Xcode: the lookup says 27.2, mas does not list it
        #expect(report.updates.first?.available == .measured("1.31"))
        #expect(report.updates.first?.sizeBytes == nil)                     // the lookup's size is for another version
        let empty = updatesMachine(f, withMas: true, masOutdated: "")
        #expect(await checker(f, env: empty, fetcher: FakeFetcher(Self.lookups)).check(sources: [.appStore]).updates.isEmpty)
    }

    @Test("mas outdated lines parse; an unknown format is nil")
    func masOutdatedParser() {
        let live = "1569813296  1Password for Safari  (8.12.34 -> 8.12.46)\n1153157709  Speedtest             (1.29    -> 1.30)\n"
        #expect(UpdateParsers.masOutdated(live) == [1569813296: "8.12.46", 1153157709: "1.30"])
        #expect(UpdateParsers.masOutdated("") == [:])
        #expect(UpdateParsers.masOutdated("Error: not signed in") == nil)
    }

    @Test("App feeds: compared by build like Sparkle; up-to-date and unreadable feeds give no row; a Homebrew app is updated through Homebrew")
    func feeds() async {
        let f = Fixture()
        let fetcher = FakeFetcher([("firefox.xml", Self.feedFirefox), ("iterm.example", Self.feedITerm), ("maccy.example", Self.feedMaccy)])
        let env = updatesMachine(f, brewJSON: Self.brewJSON)
        let feedsOnly = await checker(f, env: env, fetcher: fetcher).check(sources: [.appFeed])
        #expect(feedsOnly.updates.map(\.name) == ["Firefox", "iTerm"])
        let iterm = feedsOnly.updates[1]
        #expect(iterm.available == .measured("3.7.9") && iterm.sizeBytes == 31_400_000)
        #expect(iterm.action == .openApp(path: f.path("apps/iTerm.app")))
        #expect(feedsOnly.sources.first { $0.source == .appFeed }?.itemsChecked == 3, "four feeds, one unreadable")

        let both = await checker(f, env: env, fetcher: fetcher).check(sources: [.homebrew, .appFeed])
        #expect(both.updates.filter { $0.name == "Firefox" }.map(\.source) == [.homebrew])
    }

    @Test("macOS: compared with the running system; other Apple items show no installed version")
    func macOS() async {
        let f = Fixture()
        let text = """
        * Label: macOS Tahoe 27.3-26D50
        \tTitle: macOS Tahoe 27.3, Version: 27.3, Size: 7300000KiB, Recommended: YES, Action: restart,
        * Label: macOS Tahoe 27.1-old
        \tTitle: macOS Tahoe 27.1, Version: 27.1, Size: 1KiB, Recommended: NO,
        * Label: XProtectPayloads_10_15-157
        \tTitle: XProtectPayloads, Version: 157, Size: 23593KiB, Recommended: YES,
        """
        let report = await checker(f, env: updatesMachine(f, softwareUpdate: text), fetcher: FakeFetcher([])).check(sources: [.macOS])
        #expect(report.updates.map(\.name) == ["macOS Tahoe 27.3", "XProtectPayloads"])
        #expect(report.updates[0].installed == .measured("27.2.1"))
        #expect(report.updates[1].installed.value == nil)
        #expect(report.updates.allSatisfy { $0.action == .openSoftwareUpdate })
    }

    @Test("Sources switched off run nothing and contact nothing")
    func switchedOff() async {
        let f = Fixture()
        let env = updatesMachine(f, brewJSON: Self.brewJSON)
        let fetcher = FakeFetcher(Self.lookups)
        let report = await checker(f, env: env, fetcher: fetcher).check(sources: [])
        #expect(report.updates.isEmpty)
        #expect(report.sources.allSatisfy { $0.state == .skipped("Switched off") })
        #expect(fetcher.requested.isEmpty)
        #expect((env.commands as? FakeRunner)?.calls.isEmpty == true)
    }

    @Test("Installed apps: versions, feed and App Store receipt read from the bundle")
    func installedApps() {
        let f = Fixture()
        _ = updatesMachine(f)
        f.dir("apps/Not An App")
        let apps = InstalledApps.scan([f.path("apps")])
        #expect(apps.count == 7)
        let xcode = apps.first { $0.name == "Xcode" }
        #expect(xcode?.fromAppStore == true && xcode?.shortVersion == "27.1" && xcode?.feedURL == nil)
        #expect(apps.first { $0.name == "iTerm" }?.feedURL == URL(string: "https://iterm.example/appcast.xml"))
    }
}

@Suite("Command output as lines")
struct CommandStreamTests {
    @Test("A character cut in two by a read is decoded whole; the unfinished last line waits")
    func linesAcrossReads() {
        let bytes = Array("==> Pouring café\n🍺 done\nrest".utf8)
        // Every possible place a read can end, including inside the two-byte é and the four-byte 🍺.
        for cut in 0...bytes.count {
            var buffer = Data()
            var lines: [String] = []
            buffer.append(Data(bytes[..<cut]))
            lines += CommandStream.takeLines(&buffer)
            buffer.append(Data(bytes[cut...]))
            lines += CommandStream.takeLines(&buffer)
            #expect(lines == ["==> Pouring café", "🍺 done"], "cut at \(cut)")
            #expect(String(decoding: buffer, as: UTF8.self) == "rest")
        }
        var blank = Data("a\n\nb\n".utf8)
        #expect(CommandStream.takeLines(&blank) == ["a", "", "b"])
        #expect(blank.isEmpty)
    }
}

@Suite("A command a person watches")
struct CommandStreamRunTests {
    @Test("Every line arrives in order before the status, the unfinished last line too")
    func linesThenStatus() async {
        let lines = Mutex<[String]>([])
        let command = ToolCommand(executable: "/bin/sh", arguments: ["-c", "echo one; echo two 1>&2; printf three; exit 3"], effect: "Prints three lines")
        let status = await CommandStream.run(command) { line in lines.withLock { $0.append(line) } }
        #expect(status == 3)
        #expect(lines.withLock { $0 } == ["one", "two", "three"])
    }

    @Test("The status does not wait for a process the command left behind with the output open")
    func outputHeldOpen() async {
        let lines = Mutex<[String]>([])
        let clock = ContinuousClock()
        let start = clock.now
        let command = ToolCommand(executable: "/bin/sh", arguments: ["-c", "/bin/sleep 20 & echo started"], effect: "Leaves a sleep behind")
        let status = await CommandStream.run(command) { line in lines.withLock { $0.append(line) } }
        let seconds = (clock.now - start) / .seconds(1)
        #expect(status == 0)
        #expect(lines.withLock { $0 } == ["started"])
        #expect(seconds < 10)
    }

    @Test("A command that cannot start says so and returns -1")
    func cannotStart() async {
        let lines = Mutex<[String]>([])
        let command = ToolCommand(executable: "/definitely/not/here", arguments: [], effect: "Nothing")
        let status = await CommandStream.run(command) { line in lines.withLock { $0.append(line) } }
        #expect(status == -1)
        #expect(lines.withLock { $0 }.count == 1)
    }
}

@Suite("Running tools")
struct CommandRunnerTests {
    @Test("A timeout returns even when a process the tool left behind keeps the output open")
    func timeoutWithOutputHeldOpen() {
        let clock = ContinuousClock()
        let start = clock.now
        // The shell is stopped by the timeout; the sleep it started keeps both pipes open for 20 seconds.
        let result = SystemCommandRunner().run("/bin/sh", ["-c", "/bin/sleep 20 & echo started; wait"], searchPath: [], timeout: 0.5)
        let seconds = (clock.now - start) / .seconds(1)
        #expect(result.timedOut)
        #expect(result.status == -1)
        #expect(result.output == "started\n")
        #expect(seconds < 10)
    }

    @Test("Output and status of a tool that ends by itself")
    func plainRun() {
        let result = SystemCommandRunner().run("/bin/sh", ["-c", "echo out; echo err 1>&2; exit 3"], searchPath: [], timeout: 10)
        #expect(result == CommandResult(status: 3, output: "out\n", errorOutput: "err\n"))
    }
}

@Suite("sightglass updates")
struct UpdatesCLITests {
    @Test("Without --online only Homebrew is checked; --source narrows")
    func sources() throws {
        let plain = try PackagesCLI.parse(["updates"])
        #expect(PackagesCLI.updateSources(plain).check == [.homebrew])
        #expect(PackagesCLI.updateSources(plain).needOnline == [.appStore, .appFeed, .macOS])
        let online = try PackagesCLI.parse(["updates", "--online", "--source", "appstore", "--source", "feed"])
        #expect(PackagesCLI.updateSources(online).check == [.appStore, .appFeed])
        #expect(throws: PackagesUsageError.self) { try PackagesCLI.parse(["updates", "--source", "steam"]) }
    }
}
