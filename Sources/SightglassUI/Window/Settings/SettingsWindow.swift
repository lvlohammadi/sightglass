import AppKit
import SightglassEngine
import SightglassAI
import SightglassHistory
import SwiftUI

/// The Settings sections, in sidebar order (DESIGN.md 8.2, PRD 7.10).
enum SettingsSection: String, CaseIterable, Identifiable, Sendable {
    case general, menuBar, appearance, performance, developer, privacy, notifications, history, about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: String(localized: "General")
        case .menuBar: String(localized: "Menu bar")
        case .appearance: String(localized: "Appearance")
        case .performance: String(localized: "Performance")
        case .developer: String(localized: "Developer")
        case .privacy: String(localized: "Privacy")
        case .notifications: String(localized: "Notifications")
        case .history: String(localized: "History")
        case .about: String(localized: "About")
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .menuBar: "menubar.rectangle"
        case .appearance: "paintpalette"
        case .performance: "gauge.with.needle"
        case .developer: "chevron.left.forwardslash.chevron.right"
        case .privacy: "lock.shield"
        case .notifications: "bell"
        case .history: "clock.arrow.circlepath"
        case .about: "info.circle"
        }
    }
}

/// Settings: a sidebar of sections and the chosen one beside it. Everything takes the width
/// the window gives it; the window cannot be made narrower than its content needs.
struct SettingsRoot: View {
    @Bindable var settings: AppSettings
    var effective: () -> PerformanceMode?
    @State var section: SettingsSection = .general
    var expanded: Set<Module> = []

    static let minimumSize = NSSize(width: 700, height: 480)

    var body: some View {
        let _ = Look.observed
        NavigationSplitView {
            SettingsSidebar(selection: $section)
                .navigationSplitViewColumnWidth(min: 170, ideal: 190, max: 240)
        } detail: {
            ScrollView(.vertical) {
                content
                    .padding(20)
                    .frame(maxWidth: 640, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle(Text(section.title))
            .navigationSplitViewColumnWidth(min: 460, ideal: 560)
            // One background from the toolbar down: under a full-size toolbar too.
            .background(Tokens.Palette.window.ignoresSafeArea())
        }
        .frame(minWidth: Self.minimumSize.width, minHeight: Self.minimumSize.height)
        // Checkboxes with a visible border (macOS 27's unchecked box is borderless in light mode).
        .toggleStyle(.visibleCheckbox)
    }

    private var content: some View { sectionContent(section) }

    /// One section's content, as the detail column shows it (tests measure it).
    @ViewBuilder func sectionContent(_ section: SettingsSection) -> some View {
        switch section {
        case .general: GeneralSettings(settings: settings)
        case .menuBar: MenuBarSettings(settings: settings, expanded: expanded)
        case .appearance: AppearanceSettings(settings: settings)
        case .performance: PerformanceSettings(settings: settings, rates: .shared, effective: effective)
        case .developer: DeveloperSettingsView(settings: settings)
        case .privacy: PrivacySettingsView(connections: .shared, permissions: .shared)
        case .notifications: NotificationSettings(permissions: .shared)
        case .history: HistorySettingsView(history: .shared)
        case .about: AboutSettings(settings: settings)
        }
    }
}

/// Opens the Settings window.
///
/// Hook: `AppDelegate.openSettings()` creates it with `SettingsWindow.make(model:effective:)`.
@MainActor
enum SettingsWindow {
    static let styleMask: NSWindow.StyleMask = [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView]

    /// The Settings window's chrome, shared with `--render` so its images match the window.
    static func style(_ window: NSWindow) {
        window.styleMask = styleMask
        window.title = String(localized: "Sightglass Settings")
        window.titlebarAppearsTransparent = false
        window.toolbarStyle = .unified
    }

    static func make(settings: AppSettings, effective: @escaping () -> PerformanceMode?) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 620),
                              styleMask: styleMask, backing: .buffered, defer: false)
        style(window)
        let hosting = NSHostingView(rootView: SettingsRoot(settings: settings, effective: effective))
        hosting.sizingOptions = []
        window.contentView = hosting
        window.contentMinSize = SettingsRoot.minimumSize
        window.isReleasedWhenClosed = false
        window.setFrameAutosaveName("SightglassSettings")
        if !window.setFrameUsingName("SightglassSettings") { window.center() }
        return window
    }
}

// MARK: Sections

struct GeneralSettings: View {
    @Bindable var settings: AppSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsGroup(title: String(localized: "Start")) {
                LoginItemToggle(loginItem: .shared).padding(.horizontal, 12).padding(.vertical, 8)
                Hairline()
                UpdateSettingsRow(checker: .shared).padding(.horizontal, 12).padding(.vertical, 8)
            }
            SettingsGroup(title: String(localized: "Shortcuts")) {
                ForEach(Array(GlobalShortcut.Name.allCases.enumerated()), id: \.element) { index, name in
                    if index > 0 { Hairline() }
                    ShortcutRecorderRow(name: name, shortcuts: .shared)
                }
            }
            SettingsGroup(title: String(localized: "Figures")) {
                AdaptiveRow(String(localized: "CPU per app")) {
                    Picker("CPU per app", selection: $settings.cpuScale) {
                        ForEach(CPUScale.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                }
            }
            ScanFoldersSettings()
            SettingsGroup(title: String(localized: "Settings file")) {
                AdaptiveRow(String(localized: "Move settings to another Mac")) {
                    Button("Export…") { SettingsTransfer.exportWithPanel() }
                    Button("Import…") { SettingsTransfer.importWithPanel() }
                }
            }
            SettingsSyncGroup(sync: .shared)
        }
    }
}

struct PerformanceSettings: View {
    @Bindable var settings: AppSettings
    @Bindable var rates: UpdateRates
    var effective: () -> PerformanceMode?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            PerformanceModeSection(settings: settings, effective: effective)
            SettingsGroup(title: String(localized: "Update rate")) {
                ForEach(Array(UpdateRates.Group.allCases.enumerated()), id: \.element) { index, group in
                    if index > 0 { Hairline() }
                    AdaptiveRow(group.title) {
                        Picker(group.title, selection: Binding(get: { rates.minimum(group) }, set: { rates.set(group, $0) })) {
                            ForEach(UpdateRates.choices, id: \.self) { choice in
                                Text(choice.map { "\(Int($0)) s" } ?? String(localized: "Auto")).tag(choice)
                            }
                        }
                        .settingsPicker().labelsHidden()
                    }
                    .help("Auto: as the performance mode decides. A number: at most that often.")
                }
            }
        }
    }
}

struct PrivacySettingsView: View {
    @Bindable var connections: OutboundConnections
    @Bindable var permissions: PermissionCenter
    var feed: AIPanelModel = .shared

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Label("No telemetry. Nothing else leaves this Mac.", systemImage: "lock.shield")
                .foregroundStyle(Tokens.Palette.text2)
            SettingsGroup(title: String(localized: "Connections")) {
                OutboundConnectionsList(connections: connections).padding(12)
            }
            SettingsGroup(title: String(localized: "Background recording")) {
                BackgroundRecordingRows(history: .shared)
            }
            SettingsGroup(title: String(localized: "Coding tools")) {
                CodingToolPrivacyList(consent: feed.consent, feed: feed).padding(12)
            }
            SettingsGroup(title: String(localized: "Findings")) {
                FindingPhrasingSettings(connections: connections).padding(12)
            }
            SettingsGroup(title: String(localized: "Permissions")) {
                PermissionRow(kind: .location, center: permissions)
            }
            HelperSettingsGroup(installer: .shared)
        }
    }
}

/// The two recordings that run while no view shows them. Both off by default: with only the
/// menu bar shown, nothing else is sampled (PRD section 9).
struct BackgroundRecordingRows: View {
    @Bindable var history: HistorySettings

    var body: some View {
        AdaptiveRow(String(localized: "Network usage")) {
            Toggle("Record network usage in the background", isOn: $history.recordNetworkInBackground)
        }
        .help("Per-app traffic history, the Network traffic alert rule and Transferred in receipts, for every minute. Off: only minutes while the Network panel or window is open. Costs about 0.4% of one core.")
        Hairline()
        AdaptiveRow(String(localized: "Internet quality")) {
            Toggle("Record internet quality in the background", isOn: $history.recordQualityInBackground)
        }
        .help("A router round trip every minute (and the public target and DNS host when set), so drops appear on the Timeline. Off: quality is shown live in the Network panel and window and not recorded.")
    }
}

struct NotificationSettings: View {
    @Bindable var permissions: PermissionCenter

    var body: some View {
        SettingsGroup(title: String(localized: "Permission")) {
            PermissionRow(kind: .notifications, center: permissions)
            Text(Self.explanation(permissions.state(.notifications)))
                .font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12).padding(.bottom, 10)
        }
    }

    /// What the state means for the user, in one sentence.
    static func explanation(_ state: PermissionState) -> String {
        switch state {
        case .granted: String(localized: "Your alert rules and critical findings arrive as notifications. Their style and sound are set in System Settings › Notifications.")
        case .notAsked, .outsideApp: String(localized: "Allow notifications so your alert rules and critical findings can tell you when something needs attention.")
        case .denied: String(localized: "Notifications are turned off for Sightglass in System Settings, so alerts cannot notify you.")
        case .unavailable: String(localized: "macOS does not let Sightglass ask for notifications on this Mac.")
        }
    }
}

/// One permission's state and the one thing that can be done about it.
struct PermissionRow: View {
    let kind: PermissionKind
    @Bindable var center: PermissionCenter

    var body: some View {
        AdaptiveRow(kind.title) { PermissionControl(kind: kind, center: center) }
            .help(kind.reason)
            .task { await center.refresh(kind) }
    }
}

/// A permission's state in words, with its action: the primary one prominent.
struct PermissionControl: View {
    let kind: PermissionKind
    @Bindable var center: PermissionCenter

    var body: some View {
        HStack(spacing: 8) {
            switch center.state(kind) {
            case .granted:
                Label(String(localized: "Allowed"), systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Tokens.Palette.text2)
            case .notAsked:
                Text("Not asked yet").foregroundStyle(Tokens.Palette.text2)
                Button(String(localized: "Allow…")) { Task { await center.allow(kind) } }
                    .buttonStyle(.borderedProminent)
            case .outsideApp:
                // A development build: the same look, with the action unavailable.
                Text("Not asked yet").foregroundStyle(Tokens.Palette.text2)
                Button(String(localized: "Allow…")) {}.buttonStyle(.borderedProminent).disabled(true)
            case .denied:
                Text("Off in System Settings").foregroundStyle(Tokens.Palette.text2)
                Button(String(localized: "Open System Settings")) { center.openSettings(kind) }
            case .unavailable(let reason):
                Text(reason).foregroundStyle(Tokens.Palette.text2)
            }
        }
    }
}

struct HistorySettingsView: View {
    @Bindable var history: HistorySettings
    @State private var size: Int64? = HistorySettings.fileSize()

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsGroup(title: String(localized: "On disk")) {
                AdaptiveRow(String(localized: "Keep")) {
                    Picker("Keep", selection: $history.retentionDays) {
                        ForEach(HistorySettings.retentionChoices, id: \.self) { Text("\($0) days").tag($0) }
                    }
                    .settingsPicker().labelsHidden()
                }
                Hairline()
                AdaptiveRow(String(localized: "Largest file")) {
                    Picker("Largest file", selection: $history.capMB) {
                        ForEach(HistorySettings.capChoicesMB, id: \.self) { Text($0 >= 1_000 ? "1 GB" : "\($0) MB").tag($0) }
                    }
                    .settingsPicker().labelsHidden()
                }
                .help("When the file reaches this size, the oldest detail is first combined into coarser steps (totals are kept), and only then is the oldest history dropped.")
                Hairline()
                AdaptiveRow(String(localized: "Now")) {
                    Text(size.map { Format.diskBytes(UInt64($0)).text } ?? "—").monospacedDigit()
                        .foregroundStyle(Tokens.Palette.text2)
                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([HistoryConfiguration.defaultFileURL])
                    }
                    .disabled(size == nil)
                }
            }
            Text("Changes apply at the next launch.").font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3)
            SettingsGroup(title: String(localized: "Background recording")) {
                BackgroundRecordingRows(history: history)
            }
        }
        .onAppear { size = HistorySettings.fileSize() }
    }
}

struct AboutSettings: View {
    var settings: AppSettings
    @State private var copied = false
    /// "217 · 0b35681", "217" or nil: only what the bundle states (a `swift run` build has neither).
    static func build(_ info: [String: Any]) -> String? {
        let number = (info["CFBundleVersion"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let commit = (info["SightglassCommit"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        switch (number, commit) {
        case let (n?, c?): return "\(n) · \(c)"
        case let (n?, nil): return n
        case let (nil, c?): return c
        case (nil, nil): return nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                AppIconImage(size: 64)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Sightglass").font(.title2.weight(.semibold))
                    Text("What is using this Mac, and why.").foregroundStyle(Tokens.Palette.text2)
                }
            }
            SettingsGroup(title: String(localized: "This copy")) {
                AdaptiveRow(String(localized: "Version")) { Text(SightglassVersion.current).monospacedDigit().textSelection(.enabled) }
                if let build = Self.build(Bundle.main.infoDictionary ?? [:]) {
                    Hairline()
                    AdaptiveRow(String(localized: "Build")) { Text(build).monospacedDigit().textSelection(.enabled) }
                }
                Hairline()
                AdaptiveRow(String(localized: "Licence")) { Text("MIT") }
            }
            HStack(spacing: 16) {
                Link("Source code", destination: URL(string: "https://github.com/lvlohammadi/sightglass")!)
                Link("Report a problem", destination: URL(string: "https://github.com/lvlohammadi/sightglass/issues")!)
                Button(copied ? String(localized: "Copied") : String(localized: "Copy diagnostics")) {
                    Diagnostics.copy(settings: settings)
                    copied = true
                }
                .help(String(localized: "Version, macOS, this app's state and its log of the last hour, for a bug report. No measurements, names or paths."))
            }
        }
    }
}

/// The section list. Drawn with its own highlight and colours rather than a `List`
/// selection, whose material is grey in an inactive window and absent from captures: the
/// chosen section reads the same in the live window, an inactive one and a render.
/// ↑ and ↓ move the selection once the list has keyboard focus.
struct SettingsSidebar: View {
    @Binding var selection: SettingsSection
    @FocusState private var focused: Bool

    var body: some View {
        ScrollView(.vertical) {
            VStack(spacing: 2) {
                ForEach(SettingsSection.allCases) { section in
                    let selected = section == selection
                    Button { selection = section } label: {
                        HStack(spacing: 8) {
                            Image(systemName: section.symbol).symbolRenderingMode(.hierarchical).frame(width: 20)
                            Text(section.title).lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .foregroundStyle(selected ? Tokens.Palette.onAccent : Tokens.Palette.text1)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(selected ? Tokens.Palette.accent : Color.clear))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(10)
        }
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(.downArrow) { move(1) }
        .onKeyPress(.upArrow) { move(-1) }
        .accessibilityLabel("Settings sections")
    }

    private func move(_ step: Int) -> KeyPress.Result {
        let all = SettingsSection.allCases
        guard let index = all.firstIndex(of: selection) else { return .ignored }
        selection = all[min(max(index + step, 0), all.count - 1)]
        return .handled
    }
}

/// Per coding tool: whether its usage files may be read, and its live limits. The same stored
/// values as the switches on the AI cards.
struct CodingToolPrivacyList: View {
    @Bindable var consent: LocalFileConsent
    @Bindable var feed: AIPanelModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Read on this Mac only; nothing is sent.").font(.caption).foregroundStyle(.secondary)
            ForEach(CodingTool.allCases, id: \.self) { tool in
                Toggle("Read \(tool.displayName)'s usage files",
                       isOn: Binding(get: { consent.isAllowed(tool) }, set: { consent.set(tool, allowed: $0) }))
                live(tool).padding(.leading, 21)
            }
        }
        .onAppear { feed.refreshClaudeLiveState() }
    }

    @ViewBuilder
    private func live(_ tool: CodingTool) -> some View {
        switch tool {
        case .claudeCode:
            if feed.claudeLiveState == .taken {
                LabeledContent("Claude Code live limits") { Text("Status line in use").foregroundStyle(.secondary) }
            } else {
                Toggle("Claude Code live limits", isOn: Binding(get: { feed.claudeLiveState == .on }, set: { feed.setClaudeLive($0) }))
                    .help("Adds Sightglass as Claude Code's status line, which receives the plan's limits after each response")
            }
        case .codex:
            Toggle("Codex live limits", isOn: Binding(get: { feed.codexCLIOn }, set: { feed.codexCLIOn = $0 }))
                .help("Runs codex app-server every 5 minutes; Codex asks its server with its own sign-in")
        case .cursor, .openCode:
            EmptyView()
        }
    }
}

/// Wording findings with a model server on this Mac: the switch (the same one as in the
/// connections list) and, optionally, which model to use.
struct FindingPhrasingSettings: View {
    @Bindable var connections: OutboundConnections
    var phrasing: FindingPhrasing = .shared
    @AppStorage(FindingPhrasing.modelKey) private var model = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(OutboundConnections.Connection.findingPhrasing.title,
                   isOn: Binding(get: { connections.isOn(.findingPhrasing) }, set: { connections.set(.findingPhrasing, $0) }))
                .toggleStyle(.visibleCheckbox)
            Text("Uses a model server on this Mac (Ollama, LM Studio or similar) to reword each finding's sentence. A worded sentence is shown only when it keeps every number and name, and it is marked as generated. Alerts and notifications always use the rule's own sentence.")
                .font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                Text("Model").font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2)
                TextField(String(localized: "Smallest listed"), text: $model).textFieldStyle(.roundedBorder).controlSize(.small).frame(width: 180)
                    .onSubmit { phrasing.reset() }
                if let current = phrasing.current, connections.isOn(.findingPhrasing) {
                    Text("Using \(current.model)").font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3)
                } else if let reason = phrasing.unavailableReason, connections.isOn(.findingPhrasing) {
                    Text(reason).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3)
                }
            }
            .disabled(!connections.isOn(.findingPhrasing))
        }
    }
}
