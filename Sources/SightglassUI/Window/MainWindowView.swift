import AppKit
import SightglassEngine
import SwiftUI

/// Which area the main window shows. Shared with the controller so panels can open an area.
@MainActor @Observable
final class WindowState {
    /// The area shown. Every change is remembered, so back and forward can follow it.
    var area: WindowArea = .overview {
        didSet {
            guard area != oldValue, !navigating else { return }
            back.append(oldValue)
            if back.count > Self.historyLimit { back.removeFirst(back.count - Self.historyLimit) }
            forward.removeAll()
        }
    }
    /// The range the toolbar's range control sets, for the views that follow it.
    var range: GraphRange = .live
    private(set) var back: [WindowArea] = []
    private(set) var forward: [WindowArea] = []
    @ObservationIgnored private var navigating = false
    static let historyLimit = 50

    var canGoBack: Bool { !back.isEmpty }
    var canGoForward: Bool { !forward.isEmpty }

    func goBack() {
        guard let previous = back.popLast() else { return }
        forward.append(area)
        move(to: previous)
    }

    func goForward() {
        guard let next = forward.popLast() else { return }
        back.append(area)
        move(to: next)
    }

    private func move(to target: WindowArea) {
        navigating = true
        area = target
        navigating = false
    }
}

/// The main window: a glass sidebar of areas and the selected area. Secondary to the
/// menu bar: every area here is also reachable from a panel.
struct MainWindowView: View {
    var model: AppModel
    var coordinator: PanelCoordinator
    @Bindable var state: WindowState

    var body: some View {
        // A change of look rebuilds the window's content, as `PanelRoot` does for a panel:
        // tokens are plain reads, so the sidebar, the title bar and areas that do not change
        // every second would otherwise keep the old palette, density and figures until reopened.
        let look = Look.observed
        HStack(spacing: 0) {
            Sidebar(model: model, coordinator: coordinator, state: state)
                .frame(width: Tokens.Space.sidebarWidth)
            Rectangle().fill(Tokens.Palette.line).frame(width: 1)
            VStack(spacing: 0) {
                TitleBar(model: model, state: state)
                Hairline()
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        UpdateBanner(checker: .shared)
                        content
                    }
                        .padding(Tokens.Space.windowPad)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
            .background(Tokens.Palette.surface)
        }
        .id(look)
        .frame(minWidth: 980, minHeight: 640)
        // ⌘K inside the window opens search, whatever has focus.
        .background {
            Button("Search") {
                coordinator.actions?.toggleSearch()
            }
            .keyboardShortcut("k", modifiers: .command)
            .hidden()
        }
        // The window's content runs under its transparent title bar (MainWindowChrome); the
        // sidebar's first row and the title bar are sized for the window buttons, so the
        // title bar's safe area must not push everything down a second time.
        .ignoresSafeArea(.container, edges: .top)
        .environment(\.isInWindow, true)
    }

    @ViewBuilder private var content: some View {
        switch state.area {
        case .overview: OverviewView(model: model, state: state)
        case .cpu: CPUDetailView(model: model)
        case .memory: MemoryDetailView(model: model, coordinator: coordinator)
        case .disk: DiskDetailView(model: model, range: $state.range)
        case .power: PowerDetailView(model: model, range: $state.range)
        case .timeline: TimelineArea(model: model)
        case .apps: AppsArea(model: model)
        case .insights: InsightsArea(model: model)
        case .alerts: AlertsArea(model: model)
        case .developer: DeveloperArea(model: model)
        case .packages: PackagesArea(model: model)
        case .ai: AIArea(model: model)
        case .network: NetworkArea(model: model)
        }
    }
}

/// The toolbar (DESIGN 8.1): back and forward through the areas visited, the title with its
/// breadcrumb on detail views, the range control where the view follows it, and context chips.
private struct TitleBar: View {
    var model: AppModel
    @Bindable var state: WindowState

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 2) {
                IconButton(symbol: "chevron.left", label: String(localized: "Back")) { state.goBack() }
                    .disabled(!state.canGoBack)
                    .keyboardShortcut("[", modifiers: .command)
                IconButton(symbol: "chevron.right", label: String(localized: "Forward")) { state.goForward() }
                    .disabled(!state.canGoForward)
                    .keyboardShortcut("]", modifiers: .command)
            }
            if let parent = WindowNavigation.parent(of: state.area) {
                Button { state.area = parent } label: {
                    Text(parent.title).font(Tokens.Typography.h2).fontWeight(.medium).foregroundStyle(Tokens.Palette.text3)
                        .lineLimit(1).fixedSize()
                }
                .buttonStyle(.plain)
                .help(String(localized: "Back to \(parent.title)"))
                Text("›").font(Tokens.Typography.h2).foregroundStyle(Tokens.Palette.text3).accessibilityHidden(true)
            }
            // The title never wraps or shrinks: the chips give way first (the machine chip drops out).
            Text(state.area.title).font(Tokens.Typography.h2).foregroundStyle(Tokens.Palette.text1)
                .lineLimit(1).fixedSize()
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if WindowNavigation.followsRange(state.area) {
                RangeControl(range: $state.range).fixedSize()
            }
            ForEach(WindowNavigation.contextChips(model), id: \.self) { Chip(text: $0, style: .warn) }
            // The machine never changes: read it from the sampler's sources, not the live snapshot,
            // so the title bar is not re-evaluated every second.
            if let m = Optional(model.machine) {
                ViewThatFits(in: .horizontal) {
                    Chip(text: "\(m.modelName) · \(m.shortChip) · \(Format.bytes(m.memoryBytes).text)", style: .outline).fixedSize()
                    Color.clear.frame(width: 0, height: 0)
                }
                .layoutPriority(-1)
            }
            IconButton(symbol: model.isPaused ? "play.fill" : "pause.fill", label: model.isPaused ? String(localized: "Resume recording") : String(localized: "Pause recording")) {
                model.setPaused(!model.isPaused)
            }
        }
        .padding(.horizontal, 22)
        .frame(height: 52)
    }
}

/// What the toolbar shows for an area, as plain functions so they are tested without views.
enum WindowNavigation {
    /// Detail views sit under Overview; top-level areas have no parent.
    static func parent(of area: WindowArea) -> WindowArea? {
        switch area {
        case .cpu, .memory, .disk, .power, .network: .overview
        default: nil
        }
    }

    /// Areas whose graphs follow the toolbar's range.
    static func followsRange(_ area: WindowArea) -> Bool { area == .disk || area == .power }

    /// Short chips for what is out of the ordinary: recording paused, on battery. Both change
    /// rarely, so the toolbar is not redrawn on every sample.
    @MainActor static func contextChips(_ model: AppModel) -> [String] {
        var chips: [String] = []
        if model.isPaused { chips.append(String(localized: "Recording paused")) }
        if model.onBattery { chips.append(String(localized: "On battery")) }
        return chips
    }
}

private struct Sidebar: View {
    var model: AppModel
    var coordinator: PanelCoordinator
    @Bindable var state: WindowState

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Room for the traffic lights; the title bar already names the window.
            Color.clear.frame(height: 28)
            SidebarSearchField { coordinator.actions?.toggleSearch() }
            group([.overview, .timeline, .apps, .insights], title: nil)
            group([.developer, .packages, .ai, .network], title: String(localized: "Work"))
            Spacer()
            group([.alerts], title: nil)
            settingsButton
            recordingCard
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 14)
        .background(.ultraThinMaterial)
    }

    private func group(_ areas: [WindowArea], title: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if let title { Text(title).capStyle().padding(.horizontal, 10).padding(.bottom, 4) }
            ForEach(areas) { area in
                let on = state.area == area
                Button {
                    state.area = area
                } label: {
                    HStack(spacing: 9) {
                        Image(systemName: area.symbol)
                            .font(.system(size: 13))
                            .foregroundStyle(on ? Tokens.Palette.accentText : Tokens.Palette.text2)
                            .frame(width: 18)
                        Text(area.title).font(Tokens.Typography.bodyMedium)
                            .foregroundStyle(Tokens.Palette.text1)
                        Spacer()
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 32)
                    .background(on ? Tokens.Palette.card2 : .clear, in: RoundedRectangle(cornerRadius: Tokens.Radius.sm, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Tokens.Radius.sm, style: .continuous).strokeBorder(on ? Tokens.Palette.line : .clear, lineWidth: 1))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusRing { state.area = area }
                .accessibilityAddTraits(on ? .isSelected : [])
                .keyboardShortcut(shortcut(area), modifiers: .command)
            }
        }
    }

    private func shortcut(_ area: WindowArea) -> KeyEquivalent {
        switch area {
        case .overview: "1"
        case .timeline: "2"
        case .apps: "3"
        case .insights: "4"
        case .developer: "5"
        case .packages: "6"
        case .ai: "7"
        case .network: "8"
        case .alerts: "9"
        default: "0"
        }
    }

    private var settingsButton: some View {
        Button { coordinator.actions?.openSettings() } label: {
            HStack(spacing: 9) {
                Image(systemName: "gearshape").font(.system(size: 13)).foregroundStyle(Tokens.Palette.text2).frame(width: 18)
                Text("Settings").font(Tokens.Typography.bodyMedium).foregroundStyle(Tokens.Palette.text1)
                Spacer()
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(",", modifiers: .command)
    }

    private var recordingCard: some View { RecordingCard(model: model) }
}

/// The sidebar's recording card. Its own view, so the once-a-second change of its figures
/// re-evaluates this card only, not the whole sidebar with its buttons and shortcuts.
private struct RecordingCard: View {
    var model: AppModel

    var body: some View {
        let cost = model.snapshot?.selfCost
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                if model.isPaused {
                    Circle().fill(Tokens.Palette.text3).frame(width: 7, height: 7)
                    Text("Paused").fontWeight(.semibold).foregroundStyle(Tokens.Palette.text1)
                } else {
                    PulseDot(color: Tokens.Palette.ok)
                    Text("Sampling").fontWeight(.semibold).foregroundStyle(Tokens.Palette.text1)
                }
            }
            Text("Own cost \(Shown.from(cost?.cpu ?? .unavailable(""), unit: "%") { Format.cpuPercent($0) }.inline) CPU · \(Shown.bytes(cost?.footprintBytes ?? .unavailable("")).inline)")
        }
        .font(Tokens.Typography.small)
        .foregroundStyle(Tokens.Palette.text2)
        .padding(.vertical, 10).padding(.horizontal, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}


/// How the main window is framed: content under a transparent, hidden title bar. One place,
/// so the app and `--render` draw the same window.
@MainActor
enum MainWindowChrome {
    static let styleMask: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]

    static func apply(to window: NSWindow) {
        window.styleMask = styleMask
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
    }
}

/// The top of the main window, for `--render`: every area must start at the same top edge.
final class MainWindowGallery: GalleryEntries {
    override class var entries: [GalleryEntry] {
        [WindowArea.overview, .ai, .disk, .power].map { area in
            GalleryEntry("window-\(area.rawValue)", size: CGSize(width: 1100, height: 700), frame: .mainWindow,
                         settle: area == .ai ? 6 : nil, prepare: { context in
                // Activity cards read recorded history when they appear: the demo store is filled first.
                context.model.historyStore.open()
                _ = await (context.model.historyStore.reader as? DemoHistory)?.ready.value
                if area == .ai {
                    let kinds: Set<OwnerKind> = [.modelServer, .agentSession]
                    let activity = KindActivity()
                    await activity.loadNow(kinds, range: .hour, store: context.model.historyStore)
                    KindActivity.preloaded[kinds] = activity
                }
            }) { context in
                let state = WindowState()
                let _ = state.area = area
                MainWindowView(model: context.model, coordinator: context.coordinator, state: state)
            }
        }
    }
}

/// The sidebar's search field (DESIGN 8.1). It looks like a field and opens the same search as
/// ⌘K, where typing happens, so there is one search, not two.
struct SidebarSearchField: View {
    var open: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: open) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(Tokens.Palette.text3)
                Text("Search").foregroundStyle(Tokens.Palette.text3)
                Spacer()
                Text("⌘K").font(Tokens.Typography.spec).foregroundStyle(Tokens.Palette.text3)
            }
            .font(Tokens.Typography.small)
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(hovering ? Tokens.Palette.card2 : Tokens.Palette.card, in: RoundedRectangle(cornerRadius: Tokens.Radius.sm, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Tokens.Radius.sm, style: .continuous).strokeBorder(Tokens.Palette.line, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusRing(action: open)
        .onHover { hovering = $0 }
        .accessibilityLabel(String(localized: "Search"))
        .accessibilityHint(String(localized: "Opens search for apps, areas and actions"))
    }
}
