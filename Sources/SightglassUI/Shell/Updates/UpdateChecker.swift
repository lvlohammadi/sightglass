import os
import AppKit
import Foundation
import Observation
import SightglassEngine
import SwiftUI

/// A version as Sightglass tags it: `MAJOR.MINOR.PATCH`, optionally `-prerelease` (`0.1.0-beta.1`).
/// Ordered as semantic versioning orders them: a pre-release comes before its release.
struct ReleaseVersion: Comparable, Sendable, CustomStringConvertible {
    var core: [Int]
    var prerelease: [String]

    init?(_ text: String) {
        var text = text.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("v") { text.removeFirst() }
        let parts = text.split(separator: "-", maxSplits: 1)
        let core = parts.first.map { $0.split(separator: ".").map { Int($0) } } ?? []
        guard core.count == 3, core.allSatisfy({ $0 != nil }) else { return nil }
        self.core = core.compactMap { $0 }
        prerelease = parts.count > 1 ? parts[1].split(separator: ".").map(String.init) : []
    }

    var isPrerelease: Bool { !prerelease.isEmpty }
    var description: String { core.map(String.init).joined(separator: ".") + (isPrerelease ? "-" + prerelease.joined(separator: ".") : "") }

    static func < (a: ReleaseVersion, b: ReleaseVersion) -> Bool {
        if a.core != b.core { return a.core.lexicographicallyPrecedes(b.core) }
        if a.prerelease.isEmpty || b.prerelease.isEmpty { return !a.prerelease.isEmpty && b.prerelease.isEmpty }
        for (x, y) in zip(a.prerelease, b.prerelease) where x != y {
            switch (Int(x), Int(y)) {
            case let (i?, j?): return i < j
            case (_?, nil): return true
            case (nil, _?): return false
            default: return x < y
            }
        }
        return a.prerelease.count < b.prerelease.count
    }

    static func == (a: ReleaseVersion, b: ReleaseVersion) -> Bool { a.core == b.core && a.prerelease == b.prerelease }
}

/// One published release, as the GitHub API describes it.
struct PublishedRelease: Decodable, Equatable, Sendable {
    var tagName: String
    var name: String?
    var body: String?
    var htmlURL: URL
    var draft: Bool
    var prerelease: Bool
    var publishedAt: Date?

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name", name, body, htmlURL = "html_url", draft, prerelease, publishedAt = "published_at"
    }

    var version: ReleaseVersion? { ReleaseVersion(tagName) }
}

/// Asks GitHub once a day whether a newer Sightglass exists. It never downloads or installs
/// anything: it shows what is new and opens the release page. It contacts only
/// `api.github.com`, sends no identifier beyond a generic user agent, and stops when its
/// switch (`OutboundConnections.updateCheck`) is off.
///
/// Hook in: `AppDelegate.applicationDidFinishLaunching`: `UpdateChecker.shared.start()`;
/// Settings: `UpdateSettingsRow(checker: .shared)`; a window or the overview panel:
/// `UpdateBanner(checker: .shared)` (empty unless an update is available).
@MainActor @Observable
final class UpdateChecker {
    enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(PublishedRelease)
        case failed(String)
    }

    static let releasesURL = URL(string: "https://api.github.com/repos/lvlohammadi/sightglass/releases?per_page=10")!
    static let interval: TimeInterval = 24 * 3600
    static let lastCheckKey = UpdateCheckKeys.selfUpdate
    static let shared = UpdateChecker()

    private(set) var state: State = .idle
    private(set) var lastCheck: Date?

    private let session: URLSession
    private let url: URL
    private let current: String
    private let defaults: UserDefaults
    private let isEnabled: @MainActor () -> Bool
    private let now: @MainActor () -> Date
    @ObservationIgnored private var schedule: Task<Void, Never>?

    init(session: URLSession = URLSession(configuration: .ephemeral),
         url: URL = UpdateChecker.releasesURL,
         current: String = SightglassVersion.current,
         defaults: UserDefaults = .standard,
         isEnabled: @escaping @MainActor () -> Bool = { OutboundConnections.shared.isOn(.updateCheck) },
         now: @escaping @MainActor () -> Date = { Date() }) {
        self.session = session
        self.url = url
        self.current = current
        self.defaults = defaults
        self.isEnabled = isEnabled
        self.now = now
        UpdateCheckKeys.migrate(defaults)
        lastCheck = defaults.object(forKey: Self.lastCheckKey) as? Date
    }

    /// Whether a check is due: on, and never checked or the last check is a day old.
    var isDue: Bool {
        guard isEnabled() else { return false }
        guard let lastCheck else { return true }
        return now().timeIntervalSince(lastCheck) >= Self.interval
    }

    /// Checks now if due, then sleeps until the next check is due. One wake a day at most.
    func start() {
        schedule?.cancel()
        schedule = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if self.isDue { await self.check() }
                let since = self.lastCheck.map { self.now().timeIntervalSince($0) } ?? 0
                let wait = max(3600, Self.interval - since)
                try? await Task.sleep(for: .seconds(wait), tolerance: .seconds(600))
            }
        }
    }

    func stop() {
        schedule?.cancel()
        schedule = nil
    }

    /// Asks GitHub now (also from "Check Now"). Does nothing while the switch is off.
    func check() async {
        guard isEnabled() else { state = .idle; return }
        state = .checking
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Sightglass", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else {
                Log.updates.error("Update check answered HTTP \(status, privacy: .public)")
                state = .failed(status == 404 ? String(localized: "No public releases yet")
                                              : String(localized: "GitHub answered HTTP \(status)"))
                return
            }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let releases = try decoder.decode([PublishedRelease].self, from: data)
            lastCheck = now()
            defaults.set(lastCheck, forKey: Self.lastCheckKey)
            if let newer = Self.newest(releases, newerThan: current) {
                state = .available(newer)
                Log.updates.notice("A newer release is available: \(newer.tagName, privacy: .public)")
            } else {
                state = .upToDate
            }
        } catch is DecodingError {
            Log.updates.error("Update check: the answer could not be read")
            state = .failed(String(localized: "GitHub's answer could not be read"))
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    /// The newest release after `current`. Pre-releases count only when `current` is one
    /// itself (or a development build), so a stable install is offered stable releases only.
    static func newest(_ releases: [PublishedRelease], newerThan current: String) -> PublishedRelease? {
        guard let mine = ReleaseVersion(current) else { return nil }
        return releases
            .filter { !$0.draft && $0.htmlURL.host == "github.com" }
            .filter { mine.isPrerelease || !$0.prerelease }
            .compactMap { release in release.version.map { (release, $0) } }
            .filter { $0.1 > mine }
            .max { $0.1 < $1.1 }?.0
    }

    func openReleasePage() {
        guard case .available(let release) = state, release.htmlURL.host == "github.com" else { return }
        NSWorkspace.shared.open(release.htmlURL)
    }

    func dismiss() { if case .available = state { state = .upToDate } }

    func setStateForGallery(_ state: State) { self.state = state }
}

/// Shown only when a newer version exists: its name, what is new, and the release page.
struct UpdateBanner: View {
    @Bindable var checker: UpdateChecker

    var body: some View {
        if case .available(let release) = checker.state {
            VStack(alignment: .leading, spacing: 8) {
                Label("Sightglass \(release.version?.description ?? release.tagName) is available", systemImage: "arrow.down.circle")
                    .font(.headline)
                if let notes = release.body {
                    ReleaseNotesView(markdown: notes, limit: 8)
                }
                HStack {
                    Button("Later") { checker.dismiss() }
                    Button("Open Release Page") { checker.openReleasePage() }
                        .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                }
                .controlSize(.small)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.quaternary.opacity(0.5)))
        }
    }
}

/// The switch, when it last asked, and "Check Now".
struct UpdateSettingsRow: View {
    @Bindable var checker: UpdateChecker
    @Bindable var connections: OutboundConnections = .shared

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle("Check for updates once a day", isOn: Binding(get: { connections.isOn(.updateCheck) },
                                                                  set: { on in
                connections.set(.updateCheck, on)
                if on { checker.start() } else { checker.stop() }
            }))
            HStack(spacing: 8) {
                Text(status).font(.caption).foregroundStyle(.secondary)
                Button("Check Now") { Task { await checker.check() } }
                    .buttonStyle(.link).font(.caption)
                    .disabled(!connections.isOn(.updateCheck) || checker.state == .checking)
            }
        }
    }

    private var status: String {
        switch checker.state {
        case .checking: return String(localized: "Checking…")
        case .available(let release): return String(localized: "\(release.tagName) is available")
        case .failed(let reason): return reason
        case .idle, .upToDate:
            guard let last = checker.lastCheck else { return String(localized: "Never checked") }
            return String(localized: "Up to date, checked \(last.formatted(.relative(presentation: .named)))")
        }
    }
}

/// Release notes as GitHub writes them: list items ("- ", "* ", "1. ") become bulleted rows,
/// headings and other lines are paragraphs; each line keeps its inline Markdown (bold, code,
/// links). At most `limit` lines are shown.
struct ReleaseNotesView: View {
    var markdown: String
    var limit: Int

    enum Line: Equatable { case bullet(String), heading(String), text(String) }

    static func lines(_ markdown: String) -> [Line] {
        markdown.split(whereSeparator: \.isNewline).compactMap { raw in
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { return nil }
            for marker in ["- ", "* ", "+ "] where line.hasPrefix(marker) { return .bullet(String(line.dropFirst(2))) }
            if let dot = line.firstIndex(of: "."), line[..<dot].allSatisfy(\.isNumber), !line[..<dot].isEmpty,
               line[line.index(after: dot)...].hasPrefix(" ") {
                return .bullet(String(line[line.index(dot, offsetBy: 2)...]))
            }
            if line.hasPrefix("#") { return .heading(line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)) }
            return .text(line)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(Array(Self.lines(markdown).prefix(limit).enumerated()), id: \.offset) { _, line in
                switch line {
                case .bullet(let text):
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(verbatim: "•")
                        Text(Self.inline(text)).fixedSize(horizontal: false, vertical: true)
                    }
                case .heading(let text): Text(Self.inline(text)).fontWeight(.semibold)
                case .text(let text): Text(Self.inline(text)).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .font(.callout).foregroundStyle(.secondary)
    }

    static func inline(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
    }
}
