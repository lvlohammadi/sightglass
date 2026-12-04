import Foundation
import SightglassEngine
import SightglassHistory
import SightglassNetwork
@testable import SightglassUI
import Testing

@MainActor
@Suite struct QualityRecorderTests {
    let at = Date(timeIntervalSince1970: 1_800_000_000)
    func probe(_ rtt: Double?, error: String? = nil) -> ProbeResult {
        ProbeResult(target: IPAddress("192.0.2.1")!, sentAt: at, sequence: 1, roundTrip: rtt, ttl: nil, error: error)
    }

    @Test func roundsBecomeLatencyAndLossNeverAZeroLatency() throws {
        let both = try #require(QualityRecorder.sample(QualityRound(at: at, router: probe(0.004), publicTarget: probe(0.0215), dns: nil), interval: 30))
        let values = Dictionary(uniqueKeysWithValues: both.values.map { ($0.descriptor.key, $0.value) })
        #expect(values["quality.router"] == 4_000 && values["quality.internet"] == 21_500 && values["quality.loss"] == 0)
        #expect(both.durationNanoseconds == 30_000_000_000)
        let lost = try #require(QualityRecorder.sample(QualityRound(at: at, router: probe(nil), publicTarget: probe(nil), dns: nil), interval: 30))
        #expect(lost.values.map(\.descriptor.key) == ["quality.loss"])        // no latency for a lost probe
        #expect(lost.values.first?.value == 1_000_000)
        // A probe that could not be made at all is neither latency nor loss.
        #expect(QualityRecorder.sample(QualityRound(at: at, router: nil, publicTarget: probe(nil, error: "Unprivileged ICMP is not available (denied)"), dns: nil), interval: 30) == nil)
        // A request the network would not carry is lost, as the quality report counts it.
        let down = try #require(QualityRecorder.sample(QualityRound(at: at, router: nil, publicTarget: probe(nil, error: "no route"), dns: nil), interval: 30))
        #expect(down.values.map(\.descriptor.key) == ["quality.loss"] && down.values.first?.value == 1_000_000)
    }

    @Test func rateFollowsThePerformanceModeAndOnlyAllowedProbesRun() {
        #expect(QualityRecorder.interval(for: .efficient) == 60)
        #expect(QualityRecorder.interval(for: .balanced) == 30)
        #expect(QualityRecorder.interval(for: .detailed) == 15)
        let defaults = TestDefaults.suite("sightglass.test.quality-\(UUID().uuidString)")!
        let recorder = QualityRecorder(write: { _, _ in }, interval: { 30 }, defaults: defaults)
        #expect(recorder.settings.probeRouter && recorder.settings.publicTarget == nil && recorder.settings.dnsTestHost == nil)
        defaults.set("192.0.2.9", forKey: NetworkPanelModel.publicTargetKey)
        #expect(recorder.settings.publicTarget == "192.0.2.9")
        #expect(recorder.settings.pauseInLowPowerMode)
    }
}
