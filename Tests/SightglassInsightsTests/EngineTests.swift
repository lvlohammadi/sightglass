import Foundation
import Testing
import SightglassEngine
import SightglassHistory
@testable import SightglassInsights

/// An hour in which several rules fire at once.
func busyHour() -> Synth {
    var s = Synth()
    s.series(from: epoch, seconds: 3_600, every: 5) { i in
        let m = Double(i) / 60
        return [Synth.gauge(.memoryPressure, (30..<38).contains(m) ? 1 : 0),
                Synth.gauge(.swapUsed, 1 * gib + 1.5 * gib * min(1, m / 50)),
                Synth.gauge(.thermalPressure, (20..<26).contains(m) ? 2 : 0),
                Synth.gauge(.cpuTemperature, (20..<26).contains(m) ? 96 : 62),
                Synth.gauge(.memoryUsed, 15 * gib),
                Synth.gauge(InsightSeries.networkConnected, (44..<45).contains(m) ? 0 : 1),
                Synth.counter(.cpuTotal, rate: (5..<40).contains(m) ? 2.5 : 1.2, seconds: 5),
                Synth.counter(.systemEnergy, rate: 18, seconds: 5)]
    }
    s.owners(from: epoch, seconds: 3_600) { i in
        let m = Double(i) / 60
        var list: [(Owner, [OwnerMeasure: Double])] = [
            (finder, [.cpuTime: 0.05, .memory: 0.4 * gib]),
            (docker, [.energy: 5, .cpuTime: 0.6, .memory: 2 * gib + gib * Double(i) / 3_600]),
            (ollama, [.memory: 3 * gib, .cpuTime: 0.002]),
        ]
        if (5..<40).contains(m) { list.append((spotify, [.cpuTime: 1.3, .energy: 4, .memory: 0.5 * gib])) }
        return list
    }
    s.markers.append(Marker(time: at(28), kind: .launch, owner: docker))
    return s
}

func comparable(_ report: InsightsReport) throws -> String {
    var copy = report
    copy.cost = .zero
    let encoder = JSONOutput.encoder()
    return String(decoding: try encoder.encode(copy), as: UTF8.self)
}

@Suite struct EngineTests {
    let request = InsightsRequest(rules: Set(FindingRule.allCases), why: Set(WhyQuestion.allCases),
                                  normal: [NormalRequest(subject: .series(.memoryUsed), name: "Memory used", noun: "memory", unit: .bytes)],
                                  batteryImpact: true)

    func engine(_ h: any HistoryQuerying) -> InsightsEngine {
        InsightsEngine(history: h, timeZone: utc, coreCount: 11)
    }

    @Test func sameHistorySameOutputTwiceAndShuffled() async throws {
        let synth = busyHour()
        let ordered = await synth.build()
        let a = try await engine(ordered).evaluate(request, at: at(60))
        let b = try await engine(ordered).evaluate(request, at: at(60))
        #expect(try comparable(a) == comparable(b))
        for seed in [1, 7, 99] as [UInt64] {
            let shuffled = await synth.build(shuffleSeed: seed)
            let c = try await engine(shuffled).evaluate(request, at: at(60))
            #expect(try comparable(a) == comparable(c), "insertion order \(seed) changed the output")
        }
        #expect(Set(a.findings.map(\.rule)).isSuperset(of: [.sustainedCPU, .memoryPressure, .swapGrowth, .thermalThrottling, .idleCost,
                                                              .connectivityDrops]))
        #expect(a.findings == a.findings.ordered())
    }

    @Test func emptyRequestReadsNothing() async throws {
        let report = try await engine(await busyHour().build()).evaluate(InsightsRequest(), at: at(60))
        #expect(report.cost == .zero)
        #expect(report.findings.isEmpty && report.chains.isEmpty && report.normal.isEmpty && report.batteryImpact == nil)
    }

    @Test func costIsCountedPerQuery() async throws {
        let report = try await engine(await busyHour().build()).evaluate(InsightsRequest.allFindings, at: at(60))
        #expect(report.cost.queries > 0)
        #expect(report.cost.queries == report.cost.queriesByKind.values.reduce(0, +))
        #expect(report.cost.queries < 60, "one evaluation of every rule stays a few dozen range reads")
        let one = try await engine(await busyHour().build()).evaluate(InsightsRequest(rules: [.swapGrowth]), at: at(60))
        #expect(one.cost.queries == 1)
    }

    @Test func findingsCarryEvidenceInsideTheirEpisode() async throws {
        let report = try await engine(await busyHour().build()).evaluate(InsightsRequest.allFindings, at: at(60))
        for finding in report.findings {
            #expect(finding.evidence.range.touches(finding.episode))
            #expect(!finding.facts.isEmpty)
            #expect(finding.summary.hasSuffix("."))
            #expect(finding.id.hasPrefix(finding.rule.rawValue + "|" + finding.entity.key + "|"))
        }
    }

    @Test func noteForEveryRuleThatCouldNotJudge() async throws {
        let report = try await engine(InMemoryHistory()).evaluate(InsightsRequest.allFindings, at: at(60))
        #expect(report.findings.isEmpty)
        // Every rule either reads something or says it could not.
        #expect(Set(report.notes.map(\.rule)) == Set(FindingRule.allCases))
    }
}

@Suite struct FactFormatTests {
    @Test func unitsFollowTheEngineFormatters() {
        #expect(Fact("x", 1.14, .shareOfCore).text == "114% of a core")
        #expect(Fact("x", 3.2 * gib, .bytes).text == "3.2 GB")
        #expect(Fact("x", -3.2 * gib, .bytes).text == "−3.2 GB")
        #expect(Fact("x", 412e9, .diskBytes).text == "412 GB")
        #expect(Fact("x", 4_100, .rpm).text == "4,100 rpm")
        #expect(Fact("x", 91.4, .celsius).text == "91 °C")
        #expect(Fact("x", 0.29, .fraction, estimated: true).text == "≈ 29%")
        #expect(Fact("x", -0.18, .fractionPerHour).text == "−18%/h")
        #expect(Fact("x", 38, .minutes, estimated: true).text == "≈ 38 m")
        #expect(Fact("x", 2.125, .ratio).text == "2.1×")
        #expect(Fact("x", 0.004, .fraction).text == "<1%", "a measured non-zero value never prints as zero")
    }
}
