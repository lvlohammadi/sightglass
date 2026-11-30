import AppIntents
import SightglassUI

// Shortcuts, Spotlight and Siri actions. They run inside the app (it starts in the background
// when needed) and answer from what it already measures, through `IntentBridge`.
// `scripts/make-app.sh` extracts their metadata into Contents/Resources/Metadata.appintents.

/// A module panel, by the identifier the app uses.
enum PanelChoice: String, AppEnum {
    case overview, cpu, memory, network, disk, power, developer, ai

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Panel"
    static let caseDisplayRepresentations: [PanelChoice: DisplayRepresentation] = [
        .overview: "This Mac",
        .cpu: "CPU and GPU",
        .memory: "Memory",
        .network: "Network",
        .disk: "Disk",
        .power: "Power and heat",
        .developer: "Developer",
        .ai: "AI",
    ]
}

struct GetVitalsIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Mac Vitals"
    static let description = IntentDescription("CPU, memory, GPU and network now, as Sightglass shows them.")

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let text = try await IntentBridge.vitalsSummary()
        return .result(value: text, dialog: "\(text)")
    }
}

struct WhoIsUsingTheMacIntent: AppIntent {
    static let title: LocalizedStringResource = "Who Is Using the Mac"
    static let description = IntentDescription("The apps using the most CPU now, with their memory. CPU is a share of one core, as in Activity Monitor.")

    @Parameter(title: "Number of apps", default: 5, inclusiveRange: (1, 20))
    var limit: Int

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<[String]> & ProvidesDialog {
        let apps = try await IntentBridge.topApps(limit: limit)
        return .result(value: apps, dialog: "\(apps.joined(separator: "\n"))")
    }
}

struct OpenPanelIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Sightglass Panel"
    static let description = IntentDescription("Opens a module's panel under its menu bar item.")

    @Parameter(title: "Panel", default: .overview)
    var panel: PanelChoice

    @MainActor
    func perform() async throws -> some IntentResult {
        try IntentBridge.openPanel(panel.rawValue)
        return .result()
    }
}

struct RewindIntent: AppIntent {
    static let title: LocalizedStringResource = "Rewind the Mac"
    static let description = IntentDescription("Opens the Timeline with Rewind at a moment of the last hour, paused there.")

    @Parameter(title: "Minutes ago", default: 10, inclusiveRange: (0, 60))
    var minutesAgo: Int

    @MainActor
    func perform() async throws -> some IntentResult {
        try IntentBridge.rewind(minutesAgo: minutesAgo)
        return .result()
    }
}

struct ShowUpdatesIntent: AppIntent {
    static let title: LocalizedStringResource = "Show App Updates"
    static let description = IntentDescription("Opens Packages, whose Updates section lists newer versions of your apps and packages.")

    @MainActor
    func perform() async throws -> some IntentResult {
        try IntentBridge.showUpdates()
        return .result()
    }
}

/// Phrases for Spotlight and Siri; each must name the app.
struct SightglassShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: GetVitalsIntent(), phrases: ["Get vitals from \(.applicationName)", "How is my Mac in \(.applicationName)"],
                    shortTitle: "Vitals", systemImageName: "gauge.with.dots.needle.33percent")
        AppShortcut(intent: WhoIsUsingTheMacIntent(), phrases: ["Who is using my Mac in \(.applicationName)"],
                    shortTitle: "Who Is Using the Mac", systemImageName: "list.number")
        AppShortcut(intent: OpenPanelIntent(), phrases: ["Open a \(.applicationName) panel", "Open \(\.$panel) in \(.applicationName)"],
                    shortTitle: "Open Panel", systemImageName: "menubar.rectangle")
        AppShortcut(intent: RewindIntent(), phrases: ["Rewind my Mac in \(.applicationName)"],
                    shortTitle: "Rewind", systemImageName: "gobackward")
        AppShortcut(intent: ShowUpdatesIntent(), phrases: ["Show app updates in \(.applicationName)"],
                    shortTitle: "App Updates", systemImageName: "arrow.down.app")
    }
}
