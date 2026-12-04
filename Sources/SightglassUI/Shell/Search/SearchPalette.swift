import AppKit
import SightglassEngine
import SwiftUI

/// Everything search can find right now, from what the app already holds. Listening ports
/// are read once when the palette opens (one call, no sampling).
@MainActor
enum SearchItems {
    static func all(model: AppModel, actions: AppActions, ports: [ListeningPort]) -> [SearchItem] {
        var items: [SearchItem] = commands(model: model, actions: actions)
        let open = { (area: WindowArea) in SearchItem.Action(title: String(localized: "Open \(area.title)")) { actions.openWindow(area) } }

        for usage in model.snapshot?.attribution?.owners ?? [] {
            let owner = usage.owner
            let kind: SearchItem.Kind = switch owner.id.kind {
            case .containerRuntime: .container
            case .modelServer: .model
            case .process, .system, .other: .process
            default: .app
            }
            var second = [SearchItem.Action]()
            if let path = owner.bundlePath {
                second.append(.init(title: String(localized: "Show in Finder")) {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                })
            } else {
                second.append(copy(owner.name))
            }
            items.append(SearchItem(id: "owner.\(owner.id.kind.rawValue).\(owner.id.key)", kind: kind, title: owner.name,
                                    detail: ownerCount(usage),
                                    keywords: owner.bundlePath ?? "", actions: [open(.apps)] + second, iconPath: owner.bundlePath,
                                    symbolName: OwnerIcon.symbol(for: owner.id.kind)))
        }

        for runtime in model.developer.value?.runtimes ?? [] {
            for container in runtime.containers {
                items.append(SearchItem(id: "container.\(container.id)", kind: .container, title: container.name,
                                        detail: "\(runtime.name) · \(container.state)", keywords: container.image ?? "",
                                        actions: [open(.developer), copy(container.id)]))
            }
        }
        for worktree in model.developer.value?.worktrees ?? [] {
            let name = URL(fileURLWithPath: worktree.path).lastPathComponent
            items.append(SearchItem(id: "worktree.\(worktree.path)", kind: .worktree, title: name,
                                    detail: [worktree.repository, worktree.branch].compactMap { $0 }.joined(separator: " · "),
                                    keywords: worktree.path,
                                    actions: [open(.developer), .init(title: String(localized: "Open in Finder")) {
                                        NSWorkspace.shared.open(URL(fileURLWithPath: worktree.path))
                                    }]))
        }
        for server in model.ai.value?.models?.servers ?? [] {
            for local in server.models {
                items.append(SearchItem(id: "model.\(server.id).\(local.id)", kind: .model, title: local.name,
                                        detail: server.name, actions: [open(.ai), copy(local.name)]))
            }
        }
        for finding in model.insights.report?.findings ?? [] {
            items.append(SearchItem(id: "finding.\(finding.id)", kind: .finding, title: finding.summary,
                                    detail: SearchItem.Kind.finding.label, actions: [open(.insights), copy(finding.summary)]))
        }
        for port in ports {
            items.append(SearchItem(id: "port.\(port.proto).\(port.port).\(port.pid)", kind: .port, title: "\(port.port)",
                                    detail: "\(port.proto) · \(port.owner?.name ?? port.processName)",
                                    keywords: port.processName,
                                    actions: [open(.developer), copy("\(port.port)")]))
        }
        return items
    }

    /// Things to do, found by name: every window area, Settings, pause, quit.
    static func commands(model: AppModel, actions: AppActions) -> [SearchItem] {
        var items = WindowArea.allCases.map { area in
            SearchItem(id: "area.\(area.rawValue)", kind: .action, title: area.title, detail: String(localized: "Open in window"),
                       actions: [.init(title: String(localized: "Open")) { actions.openWindow(area) }])
        }
        items.append(SearchItem(id: "settings", kind: .action, title: String(localized: "Settings"), detail: "⌘,",
                                actions: [.init(title: String(localized: "Open")) { actions.openSettings() }]))
        items.append(SearchItem(id: "pause", kind: .action,
                                title: model.isPaused ? String(localized: "Resume sampling") : String(localized: "Pause sampling"),
                                detail: "", actions: [.init(title: String(localized: "Run")) { model.setPaused(!model.isPaused) }]))
        items.append(SearchItem(id: "quit", kind: .action, title: String(localized: "Quit Sightglass"), detail: "⌘Q",
                                actions: [.init(title: String(localized: "Quit")) { NSApp.terminate(nil) }]))
        return items
    }

    private static func copy(_ text: String) -> SearchItem.Action {
        .init(title: String(localized: "Copy")) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }
    }
}

/// The palette: a field and a list, keyboard only. ↑↓ choose, Return runs the first
/// action, ⌘Return the second, Esc closes.
struct SearchPalette: View {
    let items: [SearchItem]
    var close: () -> Void
    @State var query = ""
    @State private var selection = 0
    @FocusState private var focused: Bool

    private var results: [SearchItem] { SearchIndex.rank(items, query: query) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Apps, containers, ports, worktrees, models, findings", text: $query)
                    .textFieldStyle(.plain).font(.title3).focused($focused)
                    // The palette is the field: no focus ring drawn around the query.
                    .focusEffectDisabled()
                    .onSubmit { run(0) }
            }
            .padding(14)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        // Nothing found is said in one line, not left as an empty list.
                        if results.isEmpty {
                            Text("Nothing matches").foregroundStyle(.secondary).padding(.vertical, 12)
                        }
                        ForEach(Array(results.enumerated()), id: \.element.id) { index, item in
                            row(item, selected: index == selection).id(index)
                                .onTapGesture { selection = index; run(0) }
                        }
                    }
                    .padding(6)
                }
                .onChange(of: selection) { _, value in proxy.scrollTo(value) }
            }
            .frame(height: 320)
        }
        .frame(width: 560)
        .onAppear { focused = true }
        .onChange(of: query) { _, _ in selection = 0 }
        .onKeyPress(.downArrow) { selection = min(selection + 1, max(results.count - 1, 0)); return .handled }
        .onKeyPress(.upArrow) { selection = max(selection - 1, 0); return .handled }
        .onKeyPress(.escape) { close(); return .handled }
        .onKeyPress(.return, phases: .down) { press in
            guard press.modifiers.contains(.command) else { return .ignored }
            run(1); return .handled
        }
    }

    private func row(_ item: SearchItem, selected: Bool) -> some View {
        HStack(spacing: 10) {
            if let path = item.iconPath, let icon = IconCache.shared.icon(for: path) {
                Image(nsImage: icon).resizable().interpolation(.high).frame(width: 20, height: 20).accessibilityHidden(true)
            } else {
                Image(systemName: item.symbolName ?? item.kind.symbol).symbolRenderingMode(.hierarchical).frame(width: 20)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title).lineLimit(1)
                Text(item.detail.isEmpty ? item.kind.label : item.detail)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            if selected {
                ForEach(Array(item.actions.prefix(2).enumerated()), id: \.offset) { index, action in
                    Text(index == 0 ? "\(action.title) ↩" : "\(action.title) ⌘↩")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(selected ? Color.accentColor.opacity(0.18) : .clear))
        .contentShape(Rectangle())
    }

    private func run(_ index: Int) {
        guard results.indices.contains(selection) else { return }
        let actions = results[selection].actions
        guard actions.indices.contains(index) else { return }
        close()
        actions[index].run()
    }
}

/// Shows the palette in a floating glass panel over whatever is in front.
///
/// Hook in: `AppDelegate.applicationDidFinishLaunching`:
/// `GlobalShortcut.shared.register(.search) { [weak self] in guard let self else { return }; SearchPaletteController.shared.toggle(model: self.model, actions: self) }`
/// and ⌘K in `MainWindowView` (a hidden button with `.keyboardShortcut("k")`) calling the same.
@MainActor
final class SearchPaletteController {
    static let shared = SearchPaletteController()
    private var panel: NSPanel?
    /// What the open palette can find: for tests and the --search check.
    private(set) var items: [SearchItem] = []

    /// The palette is on screen.
    var isOpen: Bool { panel?.isVisible ?? false }

    func toggle(model: AppModel, actions: AppActions) {
        if let panel, panel.isVisible { close(); return }
        let ports = DemoMode.isOn ? DemoMode.listeningPorts : SystemPortSource().listeningPorts()
        let items = SearchItems.all(model: model, actions: actions, ports: ports)
        self.items = items
        let view = SearchPalette(items: items) { [weak self] in self?.close() }
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        let panel = FloatingCard(contentRect: NSRect(x: 0, y: 0, width: 560, height: 380))
        panel.contentView = NSHostingView(rootView: view)
        panel.onEscape = { [weak self] in self?.close() }
        if let screen = NSScreen.main {
            let frame = screen.visibleFrame
            panel.setFrameTopLeftPoint(NSPoint(x: frame.midX - 280, y: frame.maxY - frame.height * 0.2))
        }
        self.panel = panel
        NSApplication.shared.activate()
        panel.makeKeyAndOrderFront(nil)
    }

    func close() {
        items = []
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
    }
}

/// A borderless floating panel that can take keyboard focus, closes on Esc and when it
/// loses focus. Used by search and Lens.
final class FloatingCard: NSPanel {
    var onEscape: (() -> Void)?

    init(contentRect: NSRect, takesFocus: Bool = true) {
        super.init(contentRect: contentRect,
                   styleMask: takesFocus ? [.borderless, .fullSizeContentView] : [.borderless, .nonactivatingPanel, .fullSizeContentView],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .floating
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        hidesOnDeactivate = false
    }

    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onEscape?() }
    override func resignKey() {
        super.resignKey()
        onEscape?()
    }
}
