import AppKit
import SightglassEngine
import SwiftUI

/// The Shell's views in `--render`: `shell-*-dark.png` and `shell-*-light.png`, plus the first
/// run laid out right to left.
final class ShellGallery: GalleryEntries {
    override class var entries: [GalleryEntry] {
        [
            GalleryEntry("shell-first-run", size: CGSize(width: 460, height: 640), frame: .window, fit: true,
                         configure: FirstRunFlow.style) { context in
                FirstRunView(settings: context.model.settings, connections: OutboundConnections(defaults: Self.scratch), done: {})
            },
            GalleryEntry("shell-first-run-rtl", size: CGSize(width: 460, height: 640), frame: .window, fit: true,
                         configure: FirstRunFlow.style) { context in
                FirstRunView(settings: context.model.settings, connections: OutboundConnections(defaults: Self.scratch), done: {})
                    .environment(\.layoutDirection, .rightToLeft)
            },
            GalleryEntry("shell-permissions", size: CGSize(width: 420, height: 330), frame: .window, fit: true) { _ in
                VStack(spacing: 12) {
                    PermissionPrompt(kind: .location, center: Self.center(.location, .notAsked), showsInDemo: true)
                    PermissionPrompt(kind: .notifications, center: Self.center(.notifications, .denied), showsInDemo: true)
                }
                .padding(16)
            },
            GalleryEntry("shell-menu-bar-guide", size: CGSize(width: 360, height: 230), frame: .window) { _ in
                MenuBarHiddenGuide()
            },
            GalleryEntry("shell-search", size: CGSize(width: 560, height: 380), frame: .window) { context in
                SearchPalette(items: Self.searchSample(context.model), close: {}, query: "o")
            },
            GalleryEntry("shell-lens") { context in
                let summary = Self.lensSample(context.model)
                LensCard(summary: summary, icon: summary.usage?.owner.bundlePath.map { NSWorkspace.shared.icon(forFile: $0) })
            },
            GalleryEntry("shell-update", size: CGSize(width: 420, height: 250), frame: .window, fit: true) { _ in
                VStack(alignment: .leading, spacing: 16) {
                    UpdateBanner(checker: Self.updateSample)
                    UpdateSettingsRow(checker: Self.updateSample, connections: OutboundConnections(defaults: Self.scratch))
                }
                .padding(16)
            },
        ]
    }

    /// Defaults that are thrown away, so a render never changes the user's choices.
    private static var scratch: UserDefaults {
        let name = "sightglass.render.shell"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    private static func center(_ kind: PermissionKind, _ state: PermissionState) -> PermissionCenter {
        PermissionCenter(providers: [kind: FixedPermission(state)], defaults: scratch)
    }

    private static func searchSample(_ model: AppModel) -> [SearchItem] {
        let live = (model.snapshot?.attribution?.owners ?? []).prefix(6).map { usage in
            SearchItem(id: usage.owner.name, kind: .app, title: usage.owner.name,
                       detail: ownerCount(usage), actions: [.init(title: "Open Apps") {}, .init(title: "Show in Finder") {}], iconPath: usage.owner.bundlePath,
                       symbolName: OwnerIcon.symbol(for: usage.owner.id.kind))
        }
        return Array(live) + [
            SearchItem(id: "c", kind: .container, title: "postgres-dev", detail: "Docker · running", actions: [.init(title: "Open Developer") {}, .init(title: "Copy") {}]),
            SearchItem(id: "p", kind: .port, title: "5432", detail: "tcp · postgres", actions: []),
        ]
    }

    private static func lensSample(_ model: AppModel) -> LensSummary {
        let owners = model.snapshot?.attribution?.owners ?? []
        let usage = owners.first { $0.owner.id.kind == .app } ?? owners.first
        var hour: [Double?] = []
        for i in 0..<60 {
            let wave: Double = 0.05 * sin(Double(i) / 6)
            // A rise over the last ten minutes, eased in rather than a step.
            // A smooth rise over the last twelve minutes (smoothstep), as a busy build looks.
            let t = min(1, max(0, Double(i - 46) / 12))
            let burst: Double = 0.3 * t * t * (3 - 2 * t)
            hour.append(0.08 + wave + burst)
        }
        return LensSummary(appName: usage?.owner.name ?? "Terminal", usage: usage, hour: hour, hourAverage: 0.1,
                           verdict: LensSummary.verdict(now: usage?.cpu.value, hour: hour))
    }

    @MainActor private static let updateSample: UpdateChecker = {
        let checker = UpdateChecker(defaults: scratch, isEnabled: { false })
        // The next minor release after this build, so the sheet never offers an older version
        // than the one About shows.
        let parts = SightglassVersion.current.split(separator: "-")[0].split(separator: ".").compactMap { Int($0) }
        let next = parts.count >= 2 ? "\(parts[0]).\(parts[1] + 1).0" : "1.1.0"
        checker.showForGallery(PublishedRelease(
            tagName: "v\(next)", name: "Sightglass \(next)",
            body: "- **Lens**: a card for the app in front\n- Search with ⌃⌥⌘K\n- Start at login",
            htmlURL: URL(string: "https://github.com/lvlohammadi/sightglass/releases/tag/v\(next)") ?? URL(fileURLWithPath: "/"),
            draft: false, prerelease: false, publishedAt: nil))
        return checker
    }()
}

/// A permission that is always in one state, for the gallery.
@MainActor
private final class FixedPermission: PermissionProvider {
    let fixed: PermissionState
    init(_ fixed: PermissionState) { self.fixed = fixed }
    func state() async -> PermissionState { fixed }
    func request() async -> PermissionState { fixed }
}

extension UpdateChecker {
    /// Puts a release on show without asking GitHub (`--render` only).
    func showForGallery(_ release: PublishedRelease) { setStateForGallery(.available(release)) }
}
