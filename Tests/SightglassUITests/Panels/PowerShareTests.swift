import Testing
@testable import SightglassEngine
@testable import SightglassUI

/// The Power panel's owner rows: a share is of system power, or it is not shown.
@MainActor
@Suite struct PowerShareTests {
    @Test func aShareIsOfSystemPower() {
        #expect(PowerPanel.share(3, ofSystemPower: 12) == "25%")
        #expect(PowerPanel.share(0.01, ofSystemPower: 12) == "<1%")
    }

    /// Without system power there is no share: not one of the listed rows' sum.
    @Test func noShareWithoutSystemPower() {
        #expect(PowerPanel.share(3, ofSystemPower: nil) == nil)
        #expect(PowerPanel.share(3, ofSystemPower: 0) == nil)
        #expect(PowerPanel.share(nil, ofSystemPower: 12) == nil)
    }

    func owner(_ key: String, _ energy: Reading<Double>) -> OwnerUsage {
        var o = OwnerUsage.empty(owner: Owner(id: OwnerID(kind: .app, key: key), name: key))
        o.energyWatts = energy
        return o
    }

    /// The apps below the listed rows are one row, so rows, that row and the rest of the
    /// system add up to system power.
    @Test func theAppsNotListedAddUpWithTheRows() {
        let owners = [owner("A", .measured(5)), owner("B", .measured(3)), owner("C", .measured(1.5)), owner("D", .measured(0.5)),
                      owner("E", .unavailable("Energy is not reported for this app"))]
        let system = 14.0
        let remainder = Remainder.compute(owners: owners, busyCores: .unavailable(""), memoryUsed: .unavailable(""), systemPower: .measured(system))
        let listed = owners.prefix(2).compactMap(\.energyWatts.value).reduce(0, +)
        let more = PowerPanel.restEnergy(Array(owners.dropFirst(2)))
        #expect(more?.value == 2)
        #expect(more?.isEstimated == false)
        #expect(abs(listed + (more?.value ?? 0) + (remainder.energyWatts.value ?? 0) - system) < 1e-9)
    }

    /// The model keeps the sixteen busiest owners; the ones a list leaves out are all the others.
    @Test func theAppsNotListedAreEveryOtherOwnerOfTheSample() {
        let owners = (0..<40).map { owner("app\($0)", .measured(Double(40 - $0) / 10)) }
        let attribution = Attribution(owners: owners, worktrees: [], totalProcessCount: 40, unreadableProcessCount: 0, threadCount: 40,
                                      attributedCPUFraction: .measured(1), elapsedSeconds: 2)
        let rows = Array(owners.prefix(4))
        let rest = ownersNotListed(rows, in: attribution)
        #expect(rest.count == 36)
        #expect(Set(rest.map(\.id)).isDisjoint(with: Set(rows.map(\.id))))
        let all = owners.compactMap(\.energyWatts.value).reduce(0, +)
        let listed = rows.compactMap(\.energyWatts.value).reduce(0, +)
        #expect(abs(listed + (PowerPanel.restEnergy(rest)?.value ?? 0) - all) < 1e-9)
        #expect(ownersNotListed(rows, in: nil).isEmpty)
    }

    @Test func noRowForAppsThatUseOrReportNothing() {
        #expect(PowerPanel.restEnergy([]) == nil)
        #expect(PowerPanel.restEnergy([owner("A", .unavailable("")), owner("B", .unavailable(""))]) == nil)
        #expect(PowerPanel.restEnergy([owner("A", .measured(0))]) == nil)
        let mixed = PowerPanel.restEnergy([owner("A", .measured(1)), owner("B", .estimated(0.5))])
        #expect(mixed?.value == 1.5)
        #expect(mixed?.isEstimated == true)
    }
}
