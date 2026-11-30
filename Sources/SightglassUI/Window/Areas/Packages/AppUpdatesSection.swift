import AppKit
import SightglassEngine
import SightglassPackages
import SwiftUI

/// Packages › Updates: installed apps and packages with a newer version, each updated through
/// its source's own mechanism after the exact action was shown. Off until a source is switched on.
struct AppUpdatesSection: View {
    @Bindable var store: AppUpdatesStore
    @AppStorage(AppUpdatesStore.notifyKey) private var notify = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionTitle(title: String(localized: "Updates")) {
                if store.isOn {
                    if let last = store.report?.checkedAt ?? store.lastCheck {
                        Text("Checked \(AppUpdatesRows.relative(last))").font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3)
                    }
                    if store.updates.count > 1 {
                        Button(String(localized: "Update all (\(store.updates.count))…")) { store.review(store.updates) }
                            .disabled(store.runningTitle != nil)
                    }
                    Button(store.checking ? String(localized: "Checking…") : String(localized: "Check now")) { Task { await store.check() } }
                        .disabled(store.checking)
                }
            }
            if !store.isOn {
                firstUse
            } else {
                if !store.pending.isEmpty {
                    ConfirmationCard(confirmation: .of(updates: store.pending), onCancel: { store.pending = [] },
                                     onConfirm: { Task { await store.confirm() } })
                        .frame(maxWidth: 620)
                }
                if !store.output.isEmpty { outputBox }
                rows
                statuses
                Toggle(String(localized: "Notify me when updates are found"), isOn: $notify).toggleStyle(.visibleCheckbox).font(Tokens.Typography.small)
            }
        }
    }

    // MARK: First use

    /// What each source contacts and sends, with its switch. Nothing is checked until one is on.
    private var firstUse: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Sightglass can tell you when an installed app or package has a newer version. Each source contacts another host, so all start off; turn on the ones you want. Nothing is downloaded or installed without your click.")
                .font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2).fixedSize(horizontal: false, vertical: true)
            sourceSwitches
        }
        .padding(14).card(radius: 12)
    }

    private var sourceSwitches: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(UpdateSourceKind.allCases, id: \.self) { source in
                Toggle(isOn: Binding(get: { store.connections.isOn(.of(source)) }, set: { store.connections.set(.of(source), $0) })) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(AppUpdatesRows.sourceName(source)).font(Tokens.Typography.bodyMedium)
                        Text(AppUpdatesRows.hosts(source)).font(Tokens.Typography.spec).foregroundStyle(Tokens.Palette.text3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .toggleStyle(.visibleCheckbox)
            }
        }
    }

    // MARK: Rows

    private var rows: some View {
        VStack(spacing: 0) {
            if store.updates.isEmpty {
                EmptyLine(text: store.report == nil ? String(localized: "Not checked yet.") : String(localized: "Everything checked is up to date."))
            }
            ForEach(store.updates) { u in
                HStack(spacing: 10) {
                    AppUpdateIcon(update: u).frame(width: 22, height: 22)
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: 6) {
                            Text(u.name).font(Tokens.Typography.bodyMedium)
                            if u.isRunning { Chip(text: String(localized: "running"), style: .warn) }
                        }
                        Text(AppUpdatesRows.sourceName(u.source) + " · " + AppUpdatesRows.checked(u))
                            .font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    InlineValue(shown: Shown.from(u.installed) { $0 }).frame(width: 90, alignment: .trailing)
                    Text("→").foregroundStyle(Tokens.Palette.text3)
                    InlineValue(shown: Shown.from(u.available) { $0 }).frame(width: 90, alignment: .leading)
                    Text(u.sizeBytes.map { Format.diskBytes($0).text } ?? "—").foregroundStyle(Tokens.Palette.text2)
                        .help(u.sizeBytes == nil ? String(localized: "The source does not say the download size") : "")
                        .frame(width: 70, alignment: .trailing)
                    // An update is offered only when both versions are known.
                    Button(AppUpdatesRows.verb(u.action)) { store.review([u]) }
                        .disabled(store.runningTitle != nil || !AppUpdatesRows.offersUpdate(u)).help(u.action.preview)
                }
                .font(Tokens.Typography.small).monospacedDigit()
                .padding(.horizontal, 10).padding(.vertical, 5)
                Hairline()
            }
        }
        .card(radius: 12)
    }

    private var outputBox: some View {
        ScrollView {
            Text(store.output.suffix(200).joined(separator: "\n"))
                .font(Tokens.Typography.spec).foregroundStyle(Tokens.Palette.text2).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading).padding(10)
        }
        .frame(maxHeight: 160).card(radius: 10)
    }

    private var statuses: some View {
        let lines = (store.report?.sources ?? []).compactMap(AppUpdatesRows.statusLine)
        return VStack(alignment: .leading, spacing: 2) {
            ForEach(lines, id: \.self) { Text($0).font(Tokens.Typography.spec).foregroundStyle(Tokens.Palette.text3) }
            DisclosureGroup(String(localized: "Sources and what they contact")) { sourceSwitches.padding(.top, 4) }
                .font(Tokens.Typography.small)
        }
    }
}

/// The app's own icon when it is an app, else the source's symbol.
struct AppUpdateIcon: View {
    var update: AppUpdate
    var body: some View {
        if let path = update.appPath, FileManager.default.fileExists(atPath: path) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().interpolation(.high)
        } else {
            Image(systemName: AppUpdatesRows.symbol(update.source)).foregroundStyle(Tokens.Palette.text2)
        }
    }
}

/// Formatting for update rows, tested apart from the view.
enum AppUpdatesRows {
    static func sourceName(_ s: UpdateSourceKind) -> String {
        switch s {
        case .homebrew: String(localized: "Homebrew")
        case .appStore: String(localized: "App Store")
        case .appFeed: String(localized: "App's own feed")
        case .macOS: String(localized: "macOS")
        }
    }

    static func hosts(_ s: UpdateSourceKind) -> String {
        switch s {
        case .homebrew: String(localized: "Runs brew outdated. Homebrew itself refreshes its index from formulae.brew.sh when it is older than its own interval; nothing about your packages is sent.")
        case .appStore: String(localized: "Contacts itunes.apple.com once per App Store app, sending only its bundle identifier (for example com.example.App), no region, at most 20 a minute. With mas installed, mas outdated decides which apps have an update.")
        case .appFeed: String(localized: "Contacts each app's own update feed, the address in its Info.plist (for example iterm2.com), once per app; nothing else is sent.")
        case .macOS: String(localized: "Runs softwareupdate --list, which contacts Apple's software update servers; Sightglass sends nothing itself.")
        }
    }

    static func symbol(_ s: UpdateSourceKind) -> String {
        switch s {
        case .homebrew: "shippingbox"
        case .appStore: "bag"
        case .appFeed: "arrow.down.circle"
        case .macOS: "apple.logo"
        }
    }

    static func verb(_ a: UpdateAction) -> String {
        switch a {
        case .command: String(localized: "Update…")
        case .open: String(localized: "Open in App Store…")
        case .openApp: String(localized: "Open app…")
        case .openSoftwareUpdate: String(localized: "Software Update…")
        }
    }

    /// "3 h ago", as the rest of the app says it.
    static func relative(_ date: Date, now: Date = Date()) -> String {
        PackagesRows.ago(now.timeIntervalSince(date))
    }

    /// True when the row may offer its action: an unknown installed or available version never offers Update.
    static func offersUpdate(_ u: AppUpdate) -> Bool { u.installed.isAvailable && u.available.isAvailable }

    /// When the row was checked, and how old the source's own data was when it is older.
    static func checked(_ u: AppUpdate, now: Date = Date()) -> String {
        var text = String(localized: "checked \(relative(u.checkedAt, now: now))")
        if let data = u.sourceDataDate, u.checkedAt.timeIntervalSince(data) > 3600 {
            text += String(localized: ", index from \(relative(data, now: now))")
        }
        return text
    }

    /// A line for a source that did not simply check; nil for a clean check.
    static func statusLine(_ s: UpdateSourceStatus) -> String? {
        switch s.state {
        case .checked: nil
        case .skipped(let why): s.source == .homebrew || why != "Switched off" ? "\(sourceName(s.source)): \(why)" : nil
        case .failed(let why): "\(sourceName(s.source)): \(why)"
        }
    }
}
