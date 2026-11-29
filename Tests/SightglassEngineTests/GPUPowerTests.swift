import Foundation
@testable import SightglassEngine
import Testing

@Suite struct GPUPowerTests {
    typealias C = GPUEnergyCalculator.Channel

    @Test func wattsFromTheGPUEnergyChannel() {
        // 563 mJ over one second, as read on an M3 Pro at idle (nJ).
        let channels = [C(name: "GPU", unit: "mJ", value: 0), C(name: "GPU Energy", unit: "nJ", value: 563_005_522)]
        let w = GPUEnergyCalculator.watts(channels, seconds: 1)
        #expect(!w.isEstimated)
        #expect(abs((w.value ?? 0) - 0.563005522) < 1e-9)
        #expect(GPUEnergyCalculator.watts([C(name: "GPU Energy", unit: "mJ", value: 3_000)], seconds: 2).value == 1.5)
    }

    @Test func missingChannelOrUnitIsUnavailable() {
        #expect(GPUEnergyCalculator.watts([C(name: "ANE", unit: "mJ", value: 5)], seconds: 1).value == nil)
        #expect(GPUEnergyCalculator.watts([C(name: "GPU Energy", unit: "kWh", value: 5)], seconds: 1).reason?.contains("unit") == true)
        #expect(GPUEnergyCalculator.watts([C(name: "GPU Energy", unit: "nJ", value: -1)], seconds: 1).value == nil)
        #expect(GPUEnergyCalculator.watts([C(name: "GPU Energy", unit: "nJ", value: 5)], seconds: 0).value == nil)
    }

    @Test func oldSnapshotsDecodeWithoutGPUPower() throws {
        let encoded = try JSONEncoder().encode(GPUVitals(utilization: .measured(0.25), memoryInUseBytes: .unavailable("x"), name: "GPU"))
        var object = try #require(try JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        #expect(object["powerWatts"] != nil)
        object["powerWatts"] = nil      // as recorded before GPU power was read
        let old = try JSONDecoder().decode(GPUVitals.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(old.utilization == .measured(0.25) && old.powerWatts.reason == GPUVitals.powerNotRead)
    }

    @Test func readOnlyWhileAViewHoldsIt() async {
        final class Counting: GPUPowerSource, @unchecked Sendable {
            private let lock = NSLock()
            private var count = 0
            var reads: Int { lock.withLock { count } }
            func readGPUPower() -> Reading<Double> { lock.withLock { count += 1 }; return .measured(1.25) }
        }
        struct GPU: GPUSource { func readGPU() -> GPUVitals { GPUVitals(utilization: .measured(0.1), memoryInUseBytes: .measured(1), name: nil) } }
        var sources = EngineSources(machine: testMachine)
        sources.gpu = GPU()
        let power = Counting()
        sources.gpuPower = power
        let sampler = Sampler(sources: sources, clock: ManualClock())
        var s = await sampler.sampleOnce(feeds: [.gpu])
        #expect(power.reads == 0 && s.gpu.powerWatts.reason == GPUVitals.powerNotRead)
        await sampler.setGPUPowerActive(true)
        s = await sampler.sampleOnce(feeds: [.gpu])
        #expect(s.gpu.powerWatts == .measured(1.25))
        await sampler.setGPUPowerActive(false)
        s = await sampler.sampleOnce(feeds: [.gpu])
        #expect(power.reads == 1 && s.gpu.powerWatts.value == nil)
    }
}
