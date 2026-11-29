import AppKit
import SightglassEngine
import SwiftUI

/// Which area the main window shows. Shared with the controller so panels can open an area.
@MainActor @Observable
final class WindowState {
    var area: WindowArea = .overview
}

/// The main window: a glass sidebar of areas and the selected area. Secondary to the
/// menu bar: every area here is also reachable from a panel.
struct MainWindowView: View {
    var model: AppModel
    var coordinator: PanelCoordinator
    @Bindable var state: WindowState

    var body: some View {
        HStack(spacing: 0) {
            Sidebar(model: model, coordinator: coordinator, state: state)
                .frame(width: Tokens.Space.sidebarWidth)
            Rectangle().fill(Tokens.Palette.line).frame(width: 1)
            VStack(spacing: 0) {
                TitleBar(model: model, area: state.area)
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
        case .disk: DiskPanel(model: model, coordinator: coordinator)
        case .power: PowerPanel(model: model, coordinator: coordinator)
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

private struct TitleBar: View {
    var model: AppModel
    var area: WindowArea

    var body: some View {
        HStack(spacing: 10) {
            if area != .overview {
                Text("Overview ›").font(Tokens.Typography.h2).fontWeight(.medium).foregroundStyle(Tokens.Palette.text3)
            }
            Text(area.title).font(Tokens.Typography.h2).foregroundStyle(Tokens.Palette.text1)
            Spacer()
            // The machine never changes: read it from the sampler's sources, not the live snapshot,
            // so the title bar is not re-evaluated every second.
            if let m = Optional(model.machine) {
                Chip(text: "\(m.modelName) · \(m.shortChip) · \(Format.bytes(m.memoryBytes).text)", style: .outline)
            }
            IconButton(symbol: model.isPaused ? "play.fill" : "pause.fill", label: model.isPaused ? "Resume recording" : "Pause recording") {
                model.setPaused(!model.isPaused)
            }
        }
        .padding(.horizontal, 22)
        .frame(height: 52)
    }
}

private struct Sidebar: View {
    var model: AppModel
    var coordinator: PanelCoordinator
    @Bindable var state: WindowState

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Spacer()
                Text("Sightglass").font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3)
            }
            .frame(height: 28)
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
                    if area.isAvailable { state.area = area }
                } label: {
                    HStack(spacing: 9) {
                        Image(systemName: area.symbol)
                            .font(.system(size: 13))
                            .foregroundStyle(on ? Tokens.Palette.accentText : Tokens.Palette.text2)
                            .frame(width: 18)
                        Text(area.title).font(Tokens.Typography.bodyMedium)
                            .foregroundStyle(area.isAvailable ? Tokens.Palette.text1 : Tokens.Palette.text3)
                        Spacer()
                        if !area.isAvailable { Text("Later").font(Tokens.Typography.chip).foregroundStyle(Tokens.Palette.text3) }
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 32)
                    .background(on ? Tokens.Palette.card2 : .clear, in: RoundedRectangle(cornerRadius: Tokens.Radius.sm, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Tokens.Radius.sm, style: .continuous).strokeBorder(on ? Tokens.Palette.line : .clear, lineWidth: 1))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!area.isAvailable)
                .help(area.isAvailable ? "" : "\(area.title) is planned for a later milestone")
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
        [WindowArea.overview, .ai].map { area in
            GalleryEntry("window-\(area.rawValue)", size: CGSize(width: 1100, height: 700), frame: .mainWindow) { context in
                let state = WindowState()
                let _ = state.area = area
                MainWindowView(model: context.model, coordinator: context.coordinator, state: state)
            }
        }
    }
}
