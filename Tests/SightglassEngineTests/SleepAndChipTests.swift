import Foundation
import Synchronization
@testable import SightglassEngine
import SightglassHelperKit
import Testing

/// A clock whose wall time can jump ahead of monotonic time, as across a sleep.
final class SleepingClock: EngineClock {
    private let mono = Mutex<UInt64>(1_000_000_000_000)
    private let wall = Mutex<Date>(Date(timeIntervalSince1970: 2_000_000_000))
    func now() -> MonotonicTime { MonotonicTime(nanoseconds: mono.withLock { $0 }) }
    func wallNow() -> Date { wall.withLock { $0 } }
    func advance(_ seconds: Double) { mono.withLock { $0 += UInt64(seconds * 1e9) }; wall.withLock { $0 += seconds } }
    /// The Mac sleeps: wall time runs, monotonic time does not.
    func sleep(_ seconds: Double) { wall.withLock { $0 += seconds } }
}

@Suite struct SleepGapTests {
    /// Bytes counted during a sleep (Power Nap) are not divided by the second of monotonic time
    /// around it: the window starts again after a sleep, so there is no spike.
    @Test func noRateSpikeAcrossASleep() async {
        let clock = SleepingClock()
        let received = Scripted<UInt64>(0)
        var sources = EngineSources(machine: testMachine)
        sources.network = StubNetwork(received: received)
        let sampler = Sampler(sources: sources, clock: clock)
        _ = await sampler.sampleOnce(feeds: [.network])
        clock.advance(1); received.value += 1_000
        var s = await sampler.sampleOnce(feeds: [.network])
        #expect(s.network.downBytesPerSecond.value == 1_000)

        clock.sleep(3_600); received.value += 10_000_000_000      // an hour asleep, 10 GB in Power Nap
        clock.advance(1)
        s = await sampler.sampleOnce(feeds: [.network])
        #expect(s.network.downBytesPerSecond.value == nil)        // a new window, never 10 GB/s

        clock.advance(1); received.value += 2_000
        s = await sampler.sampleOnce(feeds: [.network])
        #expect(s.network.downBytesPerSecond.value == 2_000)
    }
}

@Suite struct ChipVerificationTests {
    @Test func privateSourcesAreEstimatesOnAChipNotVerified() async {
        struct GPU: GPUSource { func readGPU() -> GPUVitals { GPUVitals(utilization: .measured(0.3), memoryInUseBytes: .measured(1), name: nil) } }
        struct Power: GPUPowerSource { func readGPUPower() -> Reading<Double> { .measured(2) } }
        var other = testMachine
        other.chip = "Apple M5"
        for (machine, verified) in [(testMachine, true), (other, false)] {
            var sources = EngineSources(machine: machine)
            sources.gpu = GPU()
            sources.gpuPower = Power()
            let sampler = Sampler(sources: sources, clock: ManualClock())
            await sampler.setGPUPowerActive(true)
            let s = await sampler.sampleOnce(feeds: [.gpu])
            #expect(s.gpu.utilization.isEstimated == !verified && s.gpu.utilization.value == 0.3)
            #expect(s.gpu.powerWatts.isEstimated == !verified && s.gpu.powerWatts.value == 2)
        }
        #expect(ChipVerification.isVerified("Apple M3 Pro") && !ChipVerification.isVerified("Apple M3 Max"))
        // Unavailable stays unavailable: an estimate is never made up.
        #expect(Reading<Double>.unavailable("x").unverified.value == nil)
    }
}

@Suite struct HelperPortsTests {
    /// Other accounts' listening sockets come from the helper; the user's own reads win, and no
    /// answer leaves exactly the own list.
    @Test func helperSocketsAddOwnersWithoutDuplicates() {
        let own = [HelperListeningSocket(port: 3000, proto: "tcp", address: "127.0.0.1", pid: 10, name: "node")]
        let others = [HelperListeningSocket(port: 5432, proto: "tcp", address: "127.0.0.1", pid: 20, name: "postgres"),
                      HelperListeningSocket(port: 3000, proto: "tcp", address: "127.0.0.1", pid: 10, name: "node")]
        let merged = SystemPortSource.ports(own: own, others: others)
        #expect(Set(merged.map(\.port)) == [3000, 5432] && merged.count == 2)
        #expect(SystemPortSource.ports(own: own, others: nil).map(\.port) == [3000])
        let refused = SystemPortSource(fetch: { HelperResponse(id: $0.id, error: "refused") })
        #expect(refused.helperSockets(includeUDP: false) == nil)
        let answering = SystemPortSource(fetch: { HelperResponse(id: $0.id, sockets: others) })
        #expect(answering.helperSockets(includeUDP: false)?.count == 2)
    }
}
