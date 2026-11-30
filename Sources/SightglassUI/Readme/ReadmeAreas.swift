import SwiftUI

/// The Apps, Timeline and Alerts areas for the wiki, drawn by the image renderer instead of a
/// window capture: their views load recorded history when they appear, which an off-screen
/// capture does not wait for, so the models are loaded from the demo history first.
@MainActor
enum ReadmeAreaModels {
    static var timeline: TimelineViewModel?
    static var alerts: AlertsViewModel?

    static func prepare(model: AppModel) async {
        let store = model.historyStore
        let timeline = TimelineViewModel(source: { store.reader })
        await timeline.load()
        self.timeline = timeline
        let alerts = AlertsViewModel(history: { store.reader }, persist: false)
        alerts.owners = (model.snapshot?.attribution?.owners ?? []).prefix(12).map(\.owner)
        await alerts.refreshBacktests()
        self.alerts = alerts
    }
}

final class ReadmeAreaGallery: GalleryEntries {
    override class var entries: [GalleryEntry] {
        [
            GalleryEntry("readme-area-apps", galleryOnly: true) { context in
                AppsContent(vm: AppsViewModel(snapshot: { context.model.snapshot }, history: { context.model.historyStore.reader }))
                    .padding(16).frame(width: 1100, height: 760, alignment: .top).clipped()
            },
            GalleryEntry("readme-area-timeline", galleryOnly: true) { _ in
                if let vm = ReadmeAreaModels.timeline {
                    TimelineContent(vm: vm).padding(16).frame(width: 1100, height: 760, alignment: .top)
                }
            },
            GalleryEntry("readme-area-alerts", galleryOnly: true) { _ in
                if let vm = ReadmeAreaModels.alerts {
                    AlertsContent(vm: vm).padding(16).frame(width: 1100, height: 640, alignment: .top)
                        // The system switch is drawn by AppKit, which the image renderer cannot draw.
                        .toggleStyle(DrawnSwitchStyle())
                }
            },
        ]
    }
}

/// A switch drawn in SwiftUI, for snapshots of views whose toggles are system switches.
struct DrawnSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack {
            configuration.label
            Capsule()
                .fill(configuration.isOn ? Tokens.Palette.accentText : Tokens.Palette.card2)
                .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                    Circle().fill(.white).padding(2).shadow(color: .black.opacity(0.2), radius: 1, y: 0.5)
                }
                .frame(width: 26, height: 15)
        }
    }
}

/// The system switch, or the drawn one in a snapshot (the image renderer cannot draw AppKit's).
private struct SystemSwitch: ViewModifier {
    @Environment(\.isSnapshot) private var isSnapshot
    func body(content: Content) -> some View {
        if isSnapshot { content.toggleStyle(DrawnSwitchStyle()) } else { content.toggleStyle(.switch) }
    }
}

extension View {
    func systemSwitch() -> some View { modifier(SystemSwitch()) }
}
