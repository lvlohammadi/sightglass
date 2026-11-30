import Foundation
import SightglassAI
import SightglassDeveloper
import SightglassEngine
import SightglassHistory
import SightglassInsights
import SightglassNetwork
import SightglassPackages
@testable import SightglassUI
import Testing

/// Serialized, with one week of history shared by every test: filling a week is a few seconds of
/// work, and four fills at once starved the timing tests that run beside these.
@Suite(.serialized) struct DemoStoresTests {
    let now = Date(timeIntervalSince1970: 1_795_900_000)
    static let sharedHistory = DemoHistory.week(ending: Date(timeIntervalSince1970: 1_795_900_000), calendar: DemoStoresTests.fixedCalendar)
    static var fixedCalendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Berlin") ?? .gmt
        return c
    }
    var calendar: Calendar { Self.fixedCalendar }

    @Test func fixturesAreDeterministic() throws {
        #expect(DemoFixtures.developer(now: now) == DemoFixtures.developer(now: now))
        #expect(try DemoFixtures.ai(now: now, calendar: calendar) == DemoFixtures.ai(now: now, calendar: calendar))
        #expect(try DemoFixtures.networkSample(now: now) == DemoFixtures.networkSample(now: now))
        let a = DemoFixtures.packages(now: now), b = DemoFixtures.packages(now: now)
        #expect(a.caches == b.caches && a.toolchains == b.toolchains && a.runningJobs == b.runningJobs)
        #expect(try DemoFixtures.link() == DemoFixtures.link())
        #expect(try DemoFixtures.qualityReport(rounds: 10, now: now) == DemoFixtures.qualityReport(rounds: 10, now: now))
    }

    @Test func fixturesHaveTheShapeTheScreenshotsNeed() throws {
        let developer = DemoFixtures.developer(now: now)
        #expect(developer.worktrees.count == 5)
        #expect(Set(developer.worktrees.map(\.repository)) == ["atlas", "harbor"])
        #expect(developer.worktrees.contains { $0.merged.value == true })
        #expect(developer.agents.map(\.activity.value) == [.working, .waiting, .waiting])
        #expect(developer.runtimes.first?.containers.count == 5)
        #expect(developer.runtimes.first?.containers.filter { $0.state != "running" }.count == 1)
        #expect(DemoMode.listeningPorts.map(\.port) == [3000, 5432, 6379, 8080, 11434])

        let ai = try DemoFixtures.ai(now: now, calendar: calendar)
        #expect(ai.usage.map(\.tool) == [.claudeCode, .codex, .cursor])
        #expect(ai.usage.first?.limits.first?.used.current.value == 0.38)
        #expect(ai.models?.servers.first?.models.map(\.name) == ["qwen2.5-coder:7b", "llama3.2:3b"])
        #expect(ai.providers.count == StatusProvider.known.count)
        #expect(ai.providers.allSatisfy { !$0.needsAttention })

        let sample = try DemoFixtures.networkSample(now: now)
        #expect(sample.apps.value?.first?.app.name == "Safari")
        #expect(sample.sites.value?.contains { $0.site.label == "api.example.com" } == true)
        let quality = try DemoFixtures.qualityReport(rounds: 30, now: now)
        #expect(quality.routerStats?.rating == .good)
        #expect(quality.routerStats?.loss == 0)
        #expect((quality.routerStats?.median ?? 0) > 0.003 && (quality.routerStats?.median ?? 1) < 0.006)
        #expect(try DemoFixtures.link().wifi?.networkName.value == "Home")
        let update = DemoFixtures.packagesUpdate(now: now)
        #expect(update.caches.allSatisfy { $0.size != nil } && update.toolchains.allSatisfy { $0.size != nil })
        #expect(update.folders.count == 5)
    }

    @Test func noFixtureNamesARealPersonOrEmployer() async throws {
        let history = Self.sharedHistory
        let range = DateInterval(start: now.addingTimeInterval(-7 * 86_400), end: now)
        let texts: [String] = [
            String(describing: DemoFixtures.developer(now: now)),
            String(describing: DemoFixtures.packages(now: now)),
            String(describing: DemoFixtures.packagesUpdate(now: now)),
            String(describing: try DemoFixtures.networkSample(now: now)),
            String(describing: try DemoFixtures.link()),
            String(describing: try DemoFixtures.noTunnel()),
            String(describing: try DemoFixtures.qualityReport(rounds: 5, now: now)),
            String(describing: try DemoFixtures.qualityRound(1, now: now, dnsHost: "www.example.com")),
            String(describing: try DemoFixtures.speedTest(now: now)),
            String(describing: try DemoFixtures.ai(now: now, calendar: calendar)),
            String(describing: DemoFixtures.report(range: range, now: now)),
            String(describing: DemoMode.listeningPorts),
            String(describing: DemoFixtures.runtimeDisk),
            String(describing: try await history.stackedOwners(.memory, in: range, step: 3_600, top: 10).owners),
            String(describing: try await history.stackedWorktrees(.cpuTime, in: range, step: 3_600, top: 10).worktrees),
            String(describing: try await history.processTotals(.cpuTime, in: range, limit: 20).processes),
            String(describing: try await history.markers(in: range, kinds: Set(MarkerKind.allCases))),
        ]
        // Names that must never appear, kept encoded so the repository does not spell them out.
        let forbidden = ["ZGlnaWthbGE=", "ZGlnaWV4cHJlc3M=", "ZGV4dA=="].compactMap { Data(base64Encoded: $0).flatMap { String(data: $0, encoding: .utf8) } }
        #expect(forbidden.count == 3)
        for text in texts {
            let lower = text.lowercased()
            for name in forbidden {
                #expect(!lower.contains(name), "found a forbidden name in \(text.prefix(120))")
            }
            // Only the invented home folder appears in a path.
            for range in lower.ranges(of: "/users/") {
                #expect(lower[range.upperBound...].hasPrefix("demo/"), "found a real home folder in \(text.prefix(120))")
            }
        }
    }

    @Test func historyAnswersEveryQueryTheWindowAsks() async throws {
        let history = Self.sharedHistory
        let day = DateInterval(start: now.addingTimeInterval(-86_400), end: now)
        let week = DateInterval(start: now.addingTimeInterval(-7 * 86_400), end: now)

        let cpu = try await history.series(.cpuTotal, in: day, step: 300)
        #expect(cpu.points.count > 200)
        #expect(cpu.points.contains { $0.average > 0 })
        for descriptor in [SeriesDescriptor.memoryUsed, .networkIn, .networkOut, .diskWrite, .systemEnergy, .cpuTemperature,
                           .gpuUtilization, .batteryCharge] {
            #expect(try await !history.series(descriptor, in: week, step: 3_600).points.isEmpty, "\(descriptor.key)")
        }
        let owners = try await history.stackedOwners(.cpuTime, in: day, step: 900, top: 6)
        // The live demo engine's apps, so the window and the panels name the same ones.
        let apps: Set<String> = ["Safari", "Xcode", "Claude Code", "Codex", "Ollama", "Docker", "Music", "Photos"]
        #expect(owners.owners.count == 6 && Set(owners.owners.map(\.name)).isSubset(of: apps))
        #expect(Set(owners.owners.map(\.name)).isSuperset(of: ["Safari", "Xcode", "Claude Code"]))
        #expect(!owners.points.isEmpty)
        let processes = try await history.processTotals(.cpuTime, in: DateInterval(start: now.addingTimeInterval(-3_600), end: now), limit: 5)
        #expect(!processes.processes.isEmpty)
        let band = try await history.baselineBand(.series(.cpuTotal), window: .week, in: day, step: 3_600, timeZone: calendar.timeZone)
        #expect(band.contains { if case .ready = $0.status { true } else { false } })
        let gaps = try await history.gaps(in: week)
        #expect(gaps.count == 1 && gaps.first?.reason == .sleep)
        #expect(try await history.markers(in: week, kinds: Set(MarkerKind.allCases)).count == 3)
        #expect(try await history.hasHistory(in: day))
    }

    @Test func insightsFindTheGrowingApp() async throws {
        let history = Self.sharedHistory
        let report = try await InsightsEngine(history: history).evaluate(.allFindings, at: now)
        #expect(!report.findings.isEmpty)
        #expect(report.findings.contains { $0.rule == .leakSuspect && "\($0.entity)".contains("Safari") })
    }

    @MainActor @Test func storesAndSourcesServeTheFixtures() async throws {
        let stores = DemoMode.stores()
        await stores.developer.refresh()
        await stores.ai.refresh()
        await stores.network.refresh()
        await stores.packages.refresh()
        #expect(stores.developer.value?.worktrees.count == 5)
        #expect(stores.ai.value?.usage.count == 3)
        #expect(stores.network.value != nil)
        #expect(stores.packages.value?.caches.isEmpty == false)
        #expect(stores.historyStore.reader != nil)

        let network = DemoMode.networkSource()
        #expect(await network.qualityRound()?.router?.roundTrip != nil)
        #expect(await network.link().primaryDisplayName == "Wi-Fi")
        let filled = RenderPrefill.network(network, timeout: 10)
        #expect(filled.sample != nil && filled.latencies.count == 4 && filled.usage.count == 3)
        #expect(await DemoMode.aiSource().poll().models?.servers.count == 1)
    }
}
