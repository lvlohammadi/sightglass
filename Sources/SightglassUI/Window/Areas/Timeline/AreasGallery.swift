import Foundation
import Synchronization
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

    /// Demo state shared by an entry's `prepare` and `build`. Under `--demo` every area reads the
    /// app's own demo store and owners, so the areas tell the same story as the panels; otherwise
    /// the same invented 90 days built here and the made-up owners below.
    @MainActor final class Demo {
        /// The moment every area ends at: the store's newest recording.
        let clock = DemoEnd()
        var end: Date { clock.value }
        private(set) var history: any HistoryQuerying
        private weak var model: AppModel?
        let empty = InMemoryHistory()
        var report: InsightsReport?
        var emptyReport: InsightsReport?

        init() {
            history = DemoHistory.days(90, ending: clock.value)
        }

        /// Points every area at the app's demo store and owners when the app runs with `--demo`.
        func bind(_ context: GalleryContext) {
            guard DemoMode.isOn, model == nil else { return }
            model = context.model
            if let shared = context.model.historyStore.reader as? DemoHistory {
                history = shared
                clock.value = shared.end
            }
        }

        var attribution: Attribution? { model.map { $0.snapshot?.attribution } ?? DemoOwners.attribution }
        var totals: AppRow? { model.map { AppsTable.totals($0.snapshot) } ?? DemoOwners.totals }

        lazy var timeline = TimelineViewModel(source: { [unowned self] in history }, now: { [clock] in clock.value })
        lazy var timelineMonth = longRange(.month)
        lazy var timelineQuarter = longRange(.quarter)
        lazy var timelineEmpty = TimelineViewModel(source: { [empty] in empty }, now: { [clock] in clock.value })
        lazy var apps = AppsViewModel(attribution: { [unowned self] in attribution }, totals: { [unowned self] in totals },
                                      history: { [unowned self] in history }, now: { [clock] in clock.value })
        lazy var appsEmpty = AppsViewModel(attribution: { nil }, totals: { nil }, history: { nil })
        lazy var insights = InsightsViewModel(report: { [unowned self] in (report, .ready) }, history: { [unowned self] in history },
                                              persist: false, now: { [clock] in clock.value })
        lazy var insightsEmpty = InsightsViewModel(report: { [unowned self] in (emptyReport, .ready) }, history: { [empty] in empty },
                                                   persist: false, now: { [clock] in clock.value })
        lazy var alerts = AlertsViewModel(history: { [unowned self] in history }, persist: false, now: { [clock] in clock.value })
        lazy var alertsEmpty = AlertsViewModel(history: { [empty] in empty }, persist: false, now: { [clock] in clock.value })

        private func longRange(_ range: TimelineRange) -> TimelineViewModel {
            let vm = TimelineViewModel(source: { [unowned self] in history }, now: { [clock] in clock.value })
            vm.range = range
            return vm
        }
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
            GalleryEntry("area-timeline", size: size, frame: .mainWindow, prepare: { ctx in
                demo.bind(ctx)
                await demo.timeline.load()
                demo.timeline.select(from: 0.18, to: 0.42)
                await demo.timeline.summarize()
                demo.timeline.pin(at: 0.3)
            }) { _ in AreaFrame { TimelineContent(vm: demo.timeline) } },
            GalleryEntry("area-timeline-30d", size: size, frame: .mainWindow, prepare: { ctx in
                demo.bind(ctx)
                await demo.timelineMonth.load()
                demo.timelineMonth.pin(at: 0.93)
            }) { _ in AreaFrame { TimelineContent(vm: demo.timelineMonth) } },
            GalleryEntry("area-timeline-90d", size: size, frame: .mainWindow, prepare: { ctx in
                demo.bind(ctx)
                await demo.timelineQuarter.load()
                demo.timelineQuarter.pin(at: 0.97)
            }) { _ in AreaFrame { TimelineContent(vm: demo.timelineQuarter) } },
            GalleryEntry("area-timeline-empty", size: CGSize(width: size.width, height: 640), frame: .mainWindow, prepare: { ctx in
                demo.bind(ctx)
                await demo.timelineEmpty.load()
            }) { _ in AreaFrame { TimelineContent(vm: demo.timelineEmpty) } },
            GalleryEntry("area-apps", size: size, frame: .mainWindow, prepare: { ctx in
                demo.bind(ctx)
                demo.apps.selection = (demo.apps.rows.first { $0.name == "Xcode" } ?? demo.apps.rows.first)?.id
                await demo.apps.loadInspectorNow()
            }) { _ in AreaFrame { AppsContent(vm: demo.apps) } },
            GalleryEntry("area-apps-narrow", size: CGSize(width: 860, height: size.height), frame: .mainWindow, prepare: { ctx in
                demo.bind(ctx)
                demo.apps.selection = (demo.apps.rows.first { $0.name == "Xcode" } ?? demo.apps.rows.first)?.id
                await demo.apps.loadInspectorNow()
            }) { _ in AreaFrame { AppsContent(vm: demo.apps) } },
            GalleryEntry("area-apps-empty", size: CGSize(width: size.width, height: 520), frame: .mainWindow) { _ in
                AreaFrame { AppsContent(vm: demo.appsEmpty) }
            },
            GalleryEntry("area-insights", size: size, frame: .mainWindow, prepare: { ctx in
                demo.bind(ctx)
                demo.report = try? await InsightsEngine(history: demo.history).evaluate(.allFindings, at: demo.end)
                demo.insights.sync()
                await WhyEntry.askCurrent(demo.insights)
                await demo.insights.ask(.battery)
                for f in demo.insights.shown { await demo.insights.loadGraph(for: f) }
            }) { _ in AreaFrame { InsightsContent(vm: demo.insights, openTimeline: { _ in }) } },
            GalleryEntry("area-insights-empty", size: CGSize(width: size.width, height: 760), frame: .mainWindow, prepare: { ctx in
                demo.bind(ctx)
                demo.emptyReport = try? await InsightsEngine(history: demo.empty).evaluate(.allFindings, at: demo.end)
                demo.insightsEmpty.sync()
            }) { _ in AreaFrame { InsightsContent(vm: demo.insightsEmpty, openTimeline: { _ in }) } },
            GalleryEntry("area-alerts", size: size, frame: .mainWindow, prepare: { ctx in
                demo.bind(ctx)
                await demo.alerts.refreshBacktests()
                if let rule = demo.alerts.rules.first(where: { demo.alerts.backtests[$0.id]?.firings.isEmpty == false }) ?? demo.alerts.rules.first {
                    demo.alerts.edit(rule)
                }
            }) { _ in AreaFrame { AlertsContent(vm: demo.alerts) } },
            GalleryEntry("area-alerts-empty", size: CGSize(width: size.width, height: 640), frame: .mainWindow, prepare: { ctx in
                demo.bind(ctx)
                await demo.alertsEmpty.refreshBacktests()
            }) { _ in AreaFrame { AlertsContent(vm: demo.alertsEmpty) } },
        ]
    }
}

/// The end of the demo areas' history, readable from the view models' `now` closures.
final class DemoEnd: Sendable {
    private let stored = Mutex(Date())
    var value: Date {
        get { stored.withLock { $0 } }
        set { stored.withLock { $0 = newValue } }
    }
}

/// Made-up owners for renders, built through the engine's own Codable types.
@MainActor
enum DemoOwners {
    static func owner(_ key: String, _ name: String, _ kind: OwnerKind, bundle: String? = nil, cpu: Double, memory: Double, watts: Double,
                      disk: Double, network: Double, processes: Int, top: String) -> OwnerUsage {
        var u = OwnerUsage.empty(owner: Owner(id: OwnerID(kind: kind, key: key), name: name, bundlePath: bundle))
        u.cpu = .measured(cpu)
        u.memoryBytes = UInt64(memory * 1_073_741_824)
        u.energyWatts = .measured(watts)
        u.diskReadBytesPerSecond = .measured(disk * 0.4)
        u.diskWriteBytesPerSecond = .measured(disk * 0.6)
        u.networkBytesPerSecond = .measured(network)
        u.processCount = processes
        u.topProcessName = top
        if kind == .agentSession { u.sessionCount = 2 }
        return u
    }

    /// The same owners as the `--demo` data set; apps point at bundles macOS ships, so their own
    /// icons show where they are installed.
    static let owners: [OwnerUsage] = [
        owner("/Applications/Xcode.app", "Xcode", .app, bundle: "/Applications/Xcode.app", cpu: 3.1, memory: 3.4, watts: 10.5, disk: 2_400_000,
              network: 2_000, processes: 14, top: "swift-frontend"),
        owner("/Applications/Safari.app", "Safari", .app, bundle: "/Applications/Safari.app", cpu: 0.62, memory: 2.1, watts: 1.4, disk: 85_000,
              network: 118_000, processes: 21, top: "Safari Web Content"),
        owner("claude-code", "Claude Code", .agentSession, cpu: 0.38, memory: 0.5, watts: 0.8, disk: 260_000, network: 4_800,
              processes: 9, top: "claude"),
        owner("macos", "macOS", .system, cpu: 0.31, memory: 2.3, watts: 0.1, disk: 1_900_000, network: 22_000, processes: 248, top: "WindowServer"),
        owner("docker", "Docker", .containerRuntime, bundle: "/Applications/Docker.app", cpu: 0.2, memory: 3.7, watts: 0.4, disk: 460_000,
              network: 15_000, processes: 11, top: "com.apple.Virtualization.VirtualMachine"),
        owner("/System/Applications/Music.app", "Music", .app, bundle: "/System/Applications/Music.app", cpu: 0.06, memory: 0.26, watts: 0.15, disk: 34_000,
              network: 46_900, processes: 3, top: "Music"),
        owner("/System/Library/CoreServices/Finder.app", "Finder", .app, bundle: "/System/Library/CoreServices/Finder.app", cpu: 0.01, memory: 0.1, watts: 0.01,
              disk: 0, network: 0, processes: 1, top: "Finder"),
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
        return AppRow(id: "total", owner: nil, name: "Total", kind: AppsTable.totalKind(processes: a.totalProcessCount, gpu: .measured(0.18)),
                      cpu: .from(a.busyCores, unit: "%") { Format.cpuPercent($0) }, memory: .bytes(.measured(UInt64(memory))),
                      energy: .watts(.measured(27.0)), disk: .rate(.measured(5_300_000)), network: .rate(.measured(260_000)),
                      gpu: .percent(.measured(0.18)), cpuValue: a.busyCores.value, memoryValue: memory, energyValue: 27, diskValue: nil)
    }
}
