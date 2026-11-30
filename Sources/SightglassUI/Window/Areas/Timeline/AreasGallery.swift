import Foundation
import SightglassEngine
import SightglassHistory
import SightglassInsights
import SwiftUI

/// The Timeline, Apps, Insights and Alerts areas in `--render`, from demo data only (a made-up
/// hour and made-up owners), each with its empty state. Every load is awaited in `prepare`, so
/// the image shows the loaded area. Framed as the main window's content, as `MainWindowView`
/// lays out an area (scrolling, window padding).
final class WindowAreasGallery: GalleryEntries {
    static let size = CGSize(width: 1_180, height: 900)

    /// Demo state shared by an entry's `prepare` and `build`.
    @MainActor final class Demo {
        let end = Date()
        lazy var preview: any HistoryQuerying = PreviewHistory.hour(ending: end)
        /// Under `--demo`, the app's own demo week and live attribution: the one data set the
        /// panels, posters and these areas all read. Set by the first `prepare`.
        var appHistory: (any HistoryQuerying)?
        weak var model: AppModel?
        var history: any HistoryQuerying { appHistory ?? preview }
        let empty = InMemoryHistory()
        lazy var timeline = TimelineViewModel(source: { [unowned self] in history }, now: { [end] in end })
        lazy var timelineEmpty = TimelineViewModel(source: { [empty] in empty }, now: { [end] in end })
        lazy var apps = AppsViewModel(attribution: { [unowned self] in model.map { $0.snapshot?.attribution } ?? DemoOwners.attribution },
                                      totals: { [unowned self] in model.map { AppsTable.totals($0.snapshot) } ?? DemoOwners.totals },
                                      history: { [unowned self] in history }, now: { [end] in end })
        lazy var appsEmpty = AppsViewModel(attribution: { nil }, totals: { nil }, history: { nil })
        var report: InsightsReport?
        var emptyReport: InsightsReport?
        lazy var insights = InsightsViewModel(report: { [unowned self] in (report, .ready) }, history: { [unowned self] in history }, persist: false,
                                              now: { [end] in end })
        lazy var insightsEmpty = InsightsViewModel(report: { [unowned self] in (emptyReport, .ready) }, history: { [empty] in empty },
                                                   persist: false, now: { [end] in end })
        lazy var alerts = AlertsViewModel(history: { [unowned self] in history }, persist: false, now: { [end] in end })

        /// Points the areas at the app's demo data under `--demo`.
        func use(_ context: GalleryContext) {
            guard DemoMode.isOn, appHistory == nil else { return }
            context.model.historyStore.open()
            appHistory = context.model.historyStore.reader
            model = context.model
        }
        lazy var alertsEmpty = AlertsViewModel(history: { [empty] in empty }, persist: false, now: { [end] in end })
    }

    /// The area as the main window's content column shows it.
    struct AreaFrame<Content: View>: View {
        @ViewBuilder var content: Content
        var body: some View {
            ScrollView {
                content
                    .padding(Tokens.Space.windowPad)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .background(Tokens.Palette.surface)
            .environment(\.isInWindow, true)
        }
    }

    override class var entries: [GalleryEntry] {
        let demo = MainActor.assumeIsolated { Demo() }
        let size = Self.size
        return [
            GalleryEntry("area-timeline", size: size, frame: .mainWindow, prepare: { context in
                demo.use(context)
                await demo.timeline.load()
                demo.timeline.select(from: 0.18, to: 0.42)
                await demo.timeline.summarize()
                demo.timeline.pin(at: 0.3)
            }) { _ in AreaFrame { TimelineContent(vm: demo.timeline) } },
            GalleryEntry("area-timeline-empty", size: CGSize(width: size.width, height: 640), frame: .mainWindow, prepare: { _ in
                await demo.timelineEmpty.load()
            }) { _ in AreaFrame { TimelineContent(vm: demo.timelineEmpty) } },
            GalleryEntry("area-apps", size: size, frame: .mainWindow, prepare: { context in
                demo.use(context)
                demo.apps.selection = "app:com.apple.dt.Xcode"
                await demo.apps.loadInspectorNow()
            }) { _ in AreaFrame { AppsContent(vm: demo.apps) } },
            GalleryEntry("area-apps-narrow", size: CGSize(width: 860, height: size.height), frame: .mainWindow, prepare: { context in
                demo.use(context)
                demo.apps.selection = "app:com.apple.dt.Xcode"
                await demo.apps.loadInspectorNow()
            }) { _ in AreaFrame { AppsContent(vm: demo.apps) } },
            GalleryEntry("area-apps-empty", size: CGSize(width: size.width, height: 520), frame: .mainWindow) { _ in
                AreaFrame { AppsContent(vm: demo.appsEmpty) }
            },
            GalleryEntry("area-insights", size: size, frame: .mainWindow, prepare: { context in
                demo.use(context)
                demo.report = try? await InsightsEngine(history: demo.history).evaluate(.allFindings, at: demo.end)
                demo.insights.sync()
                await WhyEntry.askCurrent(demo.insights)
                await demo.insights.ask(.battery)
                for f in demo.insights.shown { await demo.insights.loadGraph(for: f) }
            }) { _ in AreaFrame { InsightsContent(vm: demo.insights, openTimeline: { _ in }) } },
            GalleryEntry("area-insights-empty", size: CGSize(width: size.width, height: 760), frame: .mainWindow, prepare: { _ in
                demo.emptyReport = try? await InsightsEngine(history: demo.empty).evaluate(.allFindings, at: demo.end)
                demo.insightsEmpty.sync()
            }) { _ in AreaFrame { InsightsContent(vm: demo.insightsEmpty, openTimeline: { _ in }) } },
            GalleryEntry("area-alerts", size: size, frame: .mainWindow, prepare: { context in
                demo.use(context)
                await demo.alerts.refreshBacktests()
                if let rule = demo.alerts.rules.first(where: { demo.alerts.backtests[$0.id]?.firings.isEmpty == false }) ?? demo.alerts.rules.first {
                    demo.alerts.edit(rule)
                }
            }) { _ in AreaFrame { AlertsContent(vm: demo.alerts) } },
            GalleryEntry("area-alerts-empty", size: CGSize(width: size.width, height: 640), frame: .mainWindow, prepare: { _ in
                await demo.alertsEmpty.refreshBacktests()
            }) { _ in AreaFrame { AlertsContent(vm: demo.alertsEmpty) } },
        ]
    }
}

/// Made-up owners for renders, built through the engine's own Codable types.
@MainActor
enum DemoOwners {
    static func owner(_ key: String, _ name: String, _ kind: OwnerKind, cpu: Double, memory: Double, watts: Double, disk: Double,
                      processes: Int, top: String) -> OwnerUsage {
        var u = OwnerUsage.empty(owner: Owner(id: OwnerID(kind: kind, key: key), name: name, bundlePath: nil))
        u.cpu = .measured(cpu)
        u.memoryBytes = UInt64(memory * 1_073_741_824)
        u.energyWatts = .measured(watts)
        u.diskReadBytesPerSecond = .measured(disk * 0.4)
        u.diskWriteBytesPerSecond = .measured(disk * 0.6)
        u.processCount = processes
        u.topProcessName = top
        if kind == .agentSession { u.sessionCount = 2 }
        return u
    }

    static let owners: [OwnerUsage] = [
        owner("com.apple.dt.Xcode", "Xcode", .app, cpu: 3.1, memory: 3.4, watts: 10.5, disk: 2_400_000, processes: 14, top: "swift-frontend"),
        owner("claude", "Claude Code", .agentSession, cpu: 0.95, memory: 0.9, watts: 3.2, disk: 420_000, processes: 9, top: "node"),
        owner("com.spotify.client", "Spotify", .app, cpu: 1.12, memory: 0.9, watts: 3.8, disk: 0, processes: 8, top: "Spotify Helper (Renderer)"),
        owner("com.apple.Safari", "Safari", .app, cpu: 0.42, memory: 1.6, watts: 1.4, disk: 85_000, processes: 21, top: "Safari Web Content"),
        owner("docker", "Docker", .containerRuntime, cpu: 0.25, memory: 4.2, watts: 0.4, disk: 460_000, processes: 11, top: "com.apple.Virtualization.VirtualMachine"),
        owner("macos", "macOS", .system, cpu: 0.31, memory: 2.3, watts: 0.1, disk: 1_900_000, processes: 248, top: "WindowServer"),
        owner("com.apple.finder", "Finder", .app, cpu: 0.01, memory: 0.1, watts: 0.01, disk: 0, processes: 1, top: "Finder"),
    ]

    /// An attribution decoded from the engine's JSON form (its memberwise initialiser is internal).
    static let attribution: Attribution? = {
        func reading(_ v: Double, estimated: Bool = false) -> [String: Any] { ["state": estimated ? "estimated" : "measured", "value": v] }
        guard let ownersData = try? JSONEncoder().encode(owners), let ownersJSON = try? JSONSerialization.jsonObject(with: ownersData) else { return nil }
        let busy = owners.compactMap(\.cpu.value).reduce(0, +) + 1.4
        let rows = owners.compactMap(\.cpu.value).reduce(0, +)
        let object: [String: Any] = [
            "owners": ownersJSON, "worktrees": [], "totalProcessCount": 640, "unreadableProcessCount": 180, "threadCount": 3_100,
            "attributedCPUFraction": reading(rows / busy), "elapsedSeconds": 5.0, "busyCores": reading(busy), "processesOmitted": 0,
            "remainder": ["cpu": reading(busy - rows, estimated: true), "memoryBytes": ["state": "estimated", "value": 1_700_000_000],
                          "energyWatts": reading(7.2, estimated: true)],
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: object) else { return nil }
        return try? JSONDecoder().decode(Attribution.self, from: data)
    }()

    static var totals: AppRow? {
        guard let a = attribution else { return nil }
        let memory = owners.reduce(0.0) { $0 + Double($1.memoryBytes) } + 1_700_000_000
        return AppRow(id: "total", owner: nil, name: "Total", kind: "\(a.totalProcessCount) processes",
                      cpu: .from(a.busyCores, unit: "%") { Format.cpuPercent($0) }, memory: .bytes(.measured(UInt64(memory))),
                      energy: .watts(.measured(27.0)), disk: .rate(.measured(5_300_000)), network: .rate(.measured(410_000)),
                      gpu: .percent(.measured(0.18)), cpuValue: a.busyCores.value, memoryValue: memory, energyValue: 27, diskValue: nil)
    }
}
