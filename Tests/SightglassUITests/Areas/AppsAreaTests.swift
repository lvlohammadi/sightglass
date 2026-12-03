import Foundation
import Testing
import SightglassHistory
@testable import SightglassEngine
@testable import SightglassUI

func usage(_ name: String, kind: OwnerKind = .app, cpu: Reading<Double>, memory: UInt64, energy: Reading<Double> = .measured(0.5)) -> OwnerUsage {
    var u = OwnerUsage.empty(owner: areaOwner(name, kind))
    u.cpu = cpu
    u.memoryBytes = memory
    u.energyWatts = energy
    u.processCount = 3
    return u
}

func attribution(_ owners: [OwnerUsage]) -> Attribution {
    var a = Attribution(owners: owners, worktrees: [
        WorktreeUsage(path: "/repo/feat", repository: "repo", branch: "feat", processCount: 2, cpu: .measured(1), memoryBytes: 1,
                      energyWatts: .measured(1), ownerNames: ["Xcode"]),
    ], totalProcessCount: 400, unreadableProcessCount: 120, threadCount: 2_000, attributedCPUFraction: .measured(0.8), elapsedSeconds: 5)
    a.busyCores = .measured(3)
    a.remainder = Remainder.compute(owners: owners, busyCores: .measured(3), memoryUsed: .measured(10_000_000_000), systemPower: .measured(12))
    return a
}

@MainActor @Suite struct AppsAreaTests {
    let owners = [usage("Xcode", cpu: .measured(1.2), memory: 4_000_000_000),
                  usage("Safari", cpu: .unavailable("Not readable"), memory: 900_000_000),
                  usage("Docker", kind: .containerRuntime, cpu: .measured(0.3), memory: 2_000_000_000, energy: .estimated(0.2))]

    @Test func sortPutsUnknownLastAndFilters() {
        let a = attribution(owners)
        #expect(AppsTable.rows(a, sort: .cpu, filter: "").map(\.name) == ["Xcode", "Docker", "Safari"])
        #expect(AppsTable.rows(a, sort: .memory, filter: "").map(\.name) == ["Xcode", "Docker", "Safari"])
        #expect(AppsTable.rows(a, sort: .name, filter: "").map(\.name) == ["Docker", "Safari", "Xcode"])
        #expect(AppsTable.rows(a, sort: .cpu, filter: "container").map(\.name) == ["Docker"])
        #expect(AppsTable.rows(nil, sort: .cpu, filter: "").isEmpty)
    }

    @Test func threeValueStates() throws {
        let rows = AppsTable.rows(attribution(owners), sort: .cpu, filter: "")
        let safari = try #require(rows.first { $0.name == "Safari" })
        #expect(safari.cpu.text == "—")
        #expect(safari.cpu.state == .unavailable("Not readable"))
        let docker = try #require(rows.first { $0.name == "Docker" })
        #expect(docker.energy.state == .estimated)
        #expect(rows.allSatisfy { $0.gpu.text == "—" }, "per-app GPU is never shown as a number")
        #expect(rows.allSatisfy { $0.network.text == "—" })
    }

    @Test func remainderAndTotalsAddUp() throws {
        let a = attribution(owners)
        let remainder = try #require(AppsTable.remainder(a))
        // 3 busy cores − 1.5 in rows = 1.5, an estimate.
        #expect(remainder.cpu.state == .estimated)
        #expect(abs((remainder.cpuValue ?? 0) - 1.5) < 1e-9)
        #expect(remainder.memory.state == .estimated)
        #expect(AppsTable.totals(nil) == nil)
    }

    @Test func belongsToWorktreesAndKind() {
        let a = attribution(owners)
        #expect(AppsTable.belongsTo(areaOwner("Xcode"), in: a) == ["Worktree repo / feat"])
        #expect(AppsTable.belongsTo(areaOwner("Docker", .containerRuntime), in: a) == ["Container runtime"])
    }

    @Test func viewModelSelectionAndProcessesOnlyWhenShown() async throws {
        var snapshot = Fixtures.empty()
        snapshot.attribution = attribution(owners)
        let s = snapshot
        let h = await areaHistory()
        let vm = AppsViewModel(snapshot: { s }, history: { h })
        #expect(vm.phase == .ready)
        vm.selection = "app:t.Xcode"
        #expect(vm.selectedOwner?.owner.name == "Xcode")
        for _ in 0..<100 where vm.inspector == nil { try await Task.sleep(for: .milliseconds(10)) }
        let inspector = try #require(vm.inspector)
        #expect(inspector.cpu.count == 60)
        // Areas history ends at minute 60 relative to the epoch, far from now: nothing in the last hour.
        #expect(vm.inspectorPhase == .empty("No recorded history for Xcode in the last hour"))
        vm.activate()
        #expect(vm.processes == nil, "no process sweeps in the Apps view")
        vm.deactivate()
    }

    @Test func aDiskSortBecomesTheCPUSortTheProcessTableShows() {
        let vm = AppsViewModel(snapshot: { nil }, history: { nil })
        vm.sort = .disk
        vm.mode = .processes
        #expect(vm.sort == .cpu, "the process table has no Disk column to mark")
        vm.sort = .memory
        vm.mode = .apps
        vm.mode = .processes
        #expect(vm.sort == .memory)
    }

    @Test func noSnapshotIsLoadingNotZero() {
        let vm = AppsViewModel(snapshot: { nil }, history: { nil })
        #expect(vm.phase == .loading)
        #expect(vm.rows.isEmpty)
        #expect(AppsViewModel.quitConfirmation(areaOwner("Xcode")).verb == "Quit")
    }
}

@MainActor @Suite struct AppsRenderTests {
    /// Only with `SIGHTGLASS_AREA_SHOTS`: two real engine samples and this Mac's recorded history.
    @Test func renderLive() async throws {
        guard AreaRenderer.folder != nil else { return }
        let sampler = Sampler(sources: .system())
        _ = await sampler.sampleOnce()
        try await Task.sleep(for: .seconds(2))
        let snapshot = await sampler.sampleOnce()
        let reader = RecordedPreview.reader()
        let vm = AppsViewModel(snapshot: { snapshot }, history: { reader })
        vm.selection = vm.rows.first?.id
        for _ in 0..<200 where vm.inspector == nil { try await Task.sleep(for: .milliseconds(10)) }
        AreaRenderer.write("area-apps") { AppsContent(vm: vm).environment(\.isSnapshot, true) }
        vm.mode = .processes
        vm.activate()
        for _ in 0..<400 where vm.processes == nil { try await Task.sleep(for: .milliseconds(10)) }
        vm.deactivate()
        AreaRenderer.write("area-apps-processes") { AppsContent(vm: vm).environment(\.isSnapshot, true) }
    }
}
