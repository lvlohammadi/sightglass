import Foundation
import Testing
@testable import SightglassEngine

@Suite struct CPUCalculatorTests {
    let kinds: [CoreKind] = [.efficiency, .performance]

    @Test func firstSampleIsUnavailableNotZero() {
        let now = [CoreTicks(user: 10, system: 5, idle: 100, nice: 0), CoreTicks(user: 1, system: 1, idle: 50, nice: 0)]
        let v = CPUCalculator.vitals(previous: nil, current: now, kinds: kinds, load: [1, 2, 3])
        #expect(!v.total.isAvailable)
        #expect(!v.user.isAvailable)
        #expect(v.cores.count == 2)
        #expect(v.cores.allSatisfy { !$0.usage.isAvailable })
        #expect(v.loadAverage == [1, 2, 3])
    }

    @Test func usageIsBusyOverAllTicks() {
        let before = [CoreTicks(user: 100, system: 100, idle: 100, nice: 0), CoreTicks(user: 0, system: 0, idle: 0, nice: 0)]
        let after = [CoreTicks(user: 150, system: 125, idle: 125, nice: 0), CoreTicks(user: 0, system: 0, idle: 100, nice: 0)]
        let v = CPUCalculator.vitals(previous: before, current: after, kinds: kinds, load: [])
        #expect(v.cores[0].usage == .measured(0.75))
        #expect(v.cores[1].usage == .measured(0.0))
        #expect(v.total == .measured(0.375))
        #expect(v.user == .measured(0.25))
        #expect(v.system == .measured(0.125))
        #expect(v.efficiencyAverage == .measured(0.75))
        #expect(v.performanceAverage == .measured(0.0))
        #expect(v.idle == .measured(0.625))
    }

    @Test func niceCountsAsUser() {
        let before = [CoreTicks(user: 0, system: 0, idle: 0, nice: 0)]
        let after = [CoreTicks(user: 10, system: 0, idle: 80, nice: 10)]
        let v = CPUCalculator.vitals(previous: before, current: after, kinds: [.performance], load: [])
        #expect(v.user == .measured(0.2))
        #expect(v.total == .measured(0.2))
    }

    @Test func coreWithNoTicksIsUnavailable() {
        let same = [CoreTicks(user: 5, system: 5, idle: 5, nice: 0)]
        let v = CPUCalculator.vitals(previous: same, current: same, kinds: [.performance], load: [])
        #expect(!v.cores[0].usage.isAvailable)
        #expect(!v.total.isAvailable)
    }

    @Test func backwardsCoreIsLeftOutOfTheTotal() {
        let before = [CoreTicks(user: 100, system: 0, idle: 100, nice: 0), CoreTicks(user: 0, system: 0, idle: 0, nice: 0)]
        let after = [CoreTicks(user: 50, system: 0, idle: 150, nice: 0), CoreTicks(user: 50, system: 0, idle: 50, nice: 0)]
        let v = CPUCalculator.vitals(previous: before, current: after, kinds: kinds, load: [])
        #expect(!v.cores[0].usage.isAvailable)
        #expect(v.cores[1].usage == .measured(0.5))
        #expect(v.total == .measured(0.5))
    }

    @Test func coreCountChangeIsUnavailable() {
        let before = [CoreTicks(user: 1, system: 1, idle: 1, nice: 0)]
        let after = [CoreTicks(user: 2, system: 2, idle: 2, nice: 0), CoreTicks(user: 2, system: 2, idle: 2, nice: 0)]
        let v = CPUCalculator.vitals(previous: before, current: after, kinds: kinds, load: [])
        #expect(!v.total.isAvailable)
    }
}

@Suite struct MemoryCalculatorTests {
    static let page: UInt64 = 16_384
    static func counters(pressure: Int? = 1, swapUsed: UInt64 = 0) -> MemoryCounters {
        MemoryCounters(pageSize: page, totalBytes: 1_179_648 * page, freePages: 30_000, activePages: 400_000,
                       inactivePages: 300_000, wiredPages: 150_000, compressorPages: 100_000,
                       purgeablePages: 20_000, externalPages: 200_000, internalPages: 500_000,
                       speculativePages: 5_000, swapUsedBytes: swapUsed, swapTotalBytes: 2 << 30,
                       pressureLevel: pressure)
    }

    @Test func compositionMatchesActivityMonitor() {
        let v = MemoryCalculator.vitals(current: Self.counters(), previousSwapUsed: nil, elapsedSeconds: 1)
        let p = Self.page
        #expect(v.appBytes == .measured(480_000 * p))
        #expect(v.wiredBytes == .measured(150_000 * p))
        #expect(v.compressedBytes == .measured(100_000 * p))
        #expect(v.usedBytes == .measured(730_000 * p))
        #expect(v.cachedBytes == .measured(220_000 * p))
        #expect(v.freeBytes == .measured((1_179_648 - 730_000 - 220_000) * p))
        let fraction = try! #require(v.usedFraction.value)
        #expect(abs(fraction - 730_000.0 / 1_179_648.0) < 1e-9)
    }

    @Test func pressureLevels() {
        func pressure(_ level: Int?) -> Reading<MemoryPressure> {
            MemoryCalculator.vitals(current: Self.counters(pressure: level), previousSwapUsed: nil, elapsedSeconds: 1).pressure
        }
        #expect(pressure(1) == .measured(.normal))
        #expect(pressure(2) == .measured(.warning))
        #expect(pressure(4) == .measured(.critical))
        #expect(!pressure(nil).isAvailable)
        #expect(!pressure(9).isAvailable)
    }

    @Test func swapGrowthNeedsTwoSamples() {
        let first = MemoryCalculator.vitals(current: Self.counters(swapUsed: 1_000), previousSwapUsed: nil, elapsedSeconds: 1)
        #expect(!first.swapGrowthBytesPerSecond.isAvailable)
        let grown = MemoryCalculator.vitals(current: Self.counters(swapUsed: 5_000), previousSwapUsed: 1_000, elapsedSeconds: 2)
        #expect(grown.swapGrowthBytesPerSecond == .measured(2_000))
        let shrunk = MemoryCalculator.vitals(current: Self.counters(swapUsed: 1_000), previousSwapUsed: 5_000, elapsedSeconds: 2)
        #expect(shrunk.swapGrowthBytesPerSecond == .measured(-2_000))
        let noTime = MemoryCalculator.vitals(current: Self.counters(swapUsed: 1_000), previousSwapUsed: 5_000, elapsedSeconds: 0)
        #expect(!noTime.swapGrowthBytesPerSecond.isAvailable)
    }
}

@Suite struct NetworkCalculatorTests {
    func iface(_ name: String, rx: UInt64, tx: UInt64, kind: InterfaceKind = .physical, primary: Bool = false) -> InterfaceCounters {
        InterfaceCounters(name: name, displayName: name.uppercased(), kind: kind, isPrimary: primary, receivedBytes: rx, sentBytes: tx)
    }

    @Test func firstSampleIsUnavailable() {
        let v = NetworkCalculator.vitals(previous: nil, current: [iface("en0", rx: 10, tx: 10)], elapsedSeconds: 1)
        #expect(!v.downBytesPerSecond.isAvailable)
        #expect(!v.upBytesPerSecond.isAvailable)
        #expect(!v.interfaces[0].downBytesPerSecond.isAvailable)
    }

    @Test func ratesUseElapsedTime() {
        let before = [iface("en0", rx: 1_000, tx: 500, primary: true)]
        let after = [iface("en0", rx: 5_000, tx: 1_500, primary: true)]
        let v = NetworkCalculator.vitals(previous: before, current: after, elapsedSeconds: 2)
        #expect(v.interfaces[0].downBytesPerSecond == .measured(2_000))
        #expect(v.interfaces[0].upBytesPerSecond == .measured(500))
        #expect(v.downBytesPerSecond == .measured(2_000))
        #expect(v.primaryName == "en0")
    }

    @Test func totalsCountPhysicalInterfacesOnly() {
        let before = [iface("en0", rx: 0, tx: 0), iface("utun4", rx: 0, tx: 0, kind: .tunnel), iface("lo0", rx: 0, tx: 0, kind: .loopback)]
        let after = [iface("en0", rx: 1_000, tx: 100), iface("utun4", rx: 900, tx: 90, kind: .tunnel), iface("lo0", rx: 5_000, tx: 5_000, kind: .loopback)]
        let v = NetworkCalculator.vitals(previous: before, current: after, elapsedSeconds: 1)
        #expect(v.downBytesPerSecond == .measured(1_000))
        #expect(v.upBytesPerSecond == .measured(100))
        #expect(v.interfaces.count == 3)
    }

    @Test func newInterfaceIsUnavailableAndDoesNotPoisonTheTotal() {
        let before = [iface("en0", rx: 0, tx: 0)]
        let after = [iface("en0", rx: 100, tx: 0), iface("en5", rx: 9_999, tx: 0)]
        let v = NetworkCalculator.vitals(previous: before, current: after, elapsedSeconds: 1)
        #expect(!v.interfaces[1].downBytesPerSecond.isAvailable)
        #expect(v.downBytesPerSecond == .measured(100))
    }

    @Test func backwardsCounterMakesTheTotalAnEstimate() {
        let before = [iface("en0", rx: 500, tx: 0), iface("en1", rx: 0, tx: 0)]
        let after = [iface("en0", rx: 100, tx: 0), iface("en1", rx: 300, tx: 0)]
        let v = NetworkCalculator.vitals(previous: before, current: after, elapsedSeconds: 1)
        #expect(!v.interfaces[0].downBytesPerSecond.isAvailable)
        #expect(v.downBytesPerSecond == .estimated(300))
    }

    @Test func noPhysicalInterfaceMeansUnavailable() {
        let lo = [iface("lo0", rx: 1, tx: 1, kind: .loopback)]
        let v = NetworkCalculator.vitals(previous: lo, current: lo, elapsedSeconds: 1)
        #expect(!v.downBytesPerSecond.isAvailable)
    }
}

@Suite struct DownsampleTests {
    @Test func averagesBucketsAndKeepsGaps() {
        let values: [Double?] = [1, 3, nil, nil, 5, 7]
        #expect(Downsample.buckets(values, count: 3) == [2, nil, 6])
    }

    @Test func shortSeriesAreUntouched() {
        #expect(Downsample.buckets([1, nil, 2], count: 10) == [1, nil, 2])
        #expect(Downsample.buckets([1, 2], count: 0) == [1, 2])
    }

    @Test func unevenBucketsCoverEverySample() {
        let values: [Double?] = (0..<10).map { Double($0) }
        let out = Downsample.buckets(values, count: 3)
        #expect(out.count == 3)
        #expect(out.first == 1)    // 0, 1, 2
        #expect(out.last == 7.5)   // 6, 7, 8, 9
    }
}

@Suite struct MemoryRatesTests {
    @Test func pagingRatesAndCompressionRatio() {
        var before = MemoryCalculatorTests.counters()
        before.pageins = 1_000; before.pageouts = 10
        var after = before
        after.pageins = 3_000; after.pageouts = 30
        after.uncompressedPagesInCompressor = 250_000      // 100,000 pages hold 250,000
        let v = MemoryCalculator.vitals(current: after, previous: before, elapsedSeconds: 2)
        #expect(v.pageinsPerSecond == .measured(1_000))
        #expect(v.pageoutsPerSecond == .measured(10))
        #expect(v.compressionRatio == .measured(2.5))
        let first = MemoryCalculator.vitals(current: after, previous: nil, elapsedSeconds: 0)
        #expect(!first.pageinsPerSecond.isAvailable)
    }
}

@Suite struct PurgeableEstimateTests {
    @Test func freshReadingIsMeasured() {
        #expect(PurgeableEstimate.current(reading: (5_000, 100_000), freeNow: 100_000, fresh: true) == .measured(5_000))
    }

    @Test func purgedSpaceIsTakenOffBetweenReadings() {
        // macOS purged 3,000 bytes: free rose by 3,000, so purgeable falls by the same.
        #expect(PurgeableEstimate.current(reading: (5_000, 100_000), freeNow: 103_000, fresh: false) == .estimated(2_000))
        #expect(PurgeableEstimate.current(reading: (5_000, 100_000), freeNow: 190_000, fresh: false) == .estimated(0))
        // Free space shrank: purgeable is carried over, still an estimate.
        #expect(PurgeableEstimate.current(reading: (5_000, 100_000), freeNow: 90_000, fresh: false) == .estimated(5_000))
    }

    @Test func noReadingIsUnavailable() {
        #expect(!PurgeableEstimate.current(reading: nil, freeNow: 1, fresh: false).isAvailable)
    }
}

@Suite struct UnknownIsNotZeroTests {
    @Test func missingSwapIsUnavailable() {
        var c = MemoryCalculatorTests.counters()
        c.swapUsedBytes = nil
        c.swapTotalBytes = nil
        let v = MemoryCalculator.vitals(current: c, previousSwapUsed: 1_000, elapsedSeconds: 1)
        #expect(!v.swapUsedBytes.isAvailable)
        #expect(!v.swapTotalBytes.isAvailable)
        #expect(!v.swapGrowthBytesPerSecond.isAvailable)
    }
}
