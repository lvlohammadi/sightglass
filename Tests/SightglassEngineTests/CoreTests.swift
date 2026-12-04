import Foundation
import Testing
@testable import SightglassEngine

@Suite struct ReadingTests {
    @Test func unavailableHasNoValue() {
        let r: Reading<Int> = .unavailable("no source")
        #expect(r.value == nil)
        #expect(!r.isAvailable)
        #expect(r.reason == "no source")
    }

    @Test func mapKeepsState() {
        #expect(Reading.measured(2).map { $0 * 2 } == .measured(4))
        #expect(Reading.estimated(2).map { $0 * 2 } == .estimated(4))
        #expect(Reading<Int>.unavailable("x").map { $0 * 2 } == .unavailable("x"))
    }

    @Test func jsonRoundTripsAllThreeStates() throws {
        let values: [Reading<Double>] = [.measured(23.5), .estimated(14), .unavailable("frozen counter")]
        let data = try JSONEncoder().encode(values)
        let back = try JSONDecoder().decode([Reading<Double>].self, from: data)
        #expect(back == values)
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains("\"state\":\"measured\""))
        #expect(text.contains("\"state\":\"unavailable\""))
        #expect(text.contains("\"reason\":\"frozen counter\""))
    }
}

@Suite struct RingBufferTests {
    @Test func keepsNewestInOrder() {
        var ring = RingBuffer<Int>(capacity: 3)
        for i in 1...5 { ring.append(i) }
        #expect(ring.elements == [3, 4, 5])
        #expect(ring.count == 3)
        #expect(ring.last == 5)
    }

    @Test func partialFillIsOldestFirst() {
        var ring = RingBuffer<Int>(capacity: 4)
        ring.append(7); ring.append(8)
        #expect(ring.elements == [7, 8])
        #expect(ring.count == 2)
        #expect(RingBuffer<Int>(capacity: 2).last == nil)
    }
}

@Suite struct CounterRateTests {
    @Test func dividesByElapsed() {
        #expect(CounterRate.perSecond(previous: 100, current: 300, elapsedSeconds: 2) == 100)
    }

    @Test func backwardsCounterIsNil() {
        #expect(CounterRate.perSecond(previous: 300, current: 100, elapsedSeconds: 2) == nil)
    }

    @Test func zeroOrNegativeElapsedIsNil() {
        #expect(CounterRate.perSecond(previous: 1, current: 2, elapsedSeconds: 0) == nil)
        #expect(CounterRate.perSecond(previous: 1, current: 2, elapsedSeconds: -1) == nil)
        #expect(CounterRate.perSecond(previous: 1, current: 2, elapsedSeconds: .nan) == nil)
    }

    @Test func noElapsedTimeIsNotReportedAsAReset() {
        let noTime = CounterRate.reading(previous: 1, current: 2, elapsedSeconds: 0)
        let reset = CounterRate.reading(previous: 2, current: 1, elapsedSeconds: 1)
        #expect(noTime.value == nil && reset.value == nil)
        #expect(noTime.reason != reset.reason)
        #expect(CounterRate.reading(previous: nil, current: 2, elapsedSeconds: 0).reason != noTime.reason)
        #expect(CounterRate.reading(previous: 1, current: 3, elapsedSeconds: 2).value == 1)
    }
}

@Suite struct MonotonicTimeTests {
    @Test func secondsSince() {
        let a = MonotonicTime(nanoseconds: 1_000_000_000)
        let b = MonotonicTime(nanoseconds: 3_500_000_000)
        #expect(b.seconds(since: a) == 2.5)
        #expect(a.seconds(since: b) == -2.5)
    }

    @Test func systemClockAdvances() {
        let clock = SystemClock()
        let a = clock.now()
        usleep(2_000)
        #expect(clock.now() > a)
    }
}

@Suite struct FormatTests {
    @Test func percent() {
        #expect(Format.percent(0.234) == "23")
        #expect(Format.percent(1.0) == "100")
        #expect(Format.percent(0.004) == "<1")
        #expect(Format.percent(0) == "0")
        #expect(Format.percent(0.005) == "1")   // half up
        #expect(Format.percent(.nan) == "—")
    }

    /// Audit D4: a measured non-zero value is never printed as zero, at any number of decimals.
    @Test func nonZeroNeverPrintsAsZero() {
        #expect(Format.fixed(0.03, decimals: 1) == "<0.1")
        #expect(Format.fixed(0.4, decimals: 0) == "<1")
        #expect(Format.fixed(0.004, decimals: 2) == "<0.01")
        #expect(Format.fixed(0.05, decimals: 1) == "0.1")
        #expect(Format.fixed(0, decimals: 1) == "0.0")
        #expect(Format.fixed(-0.0001, decimals: 1) == "0.0")
        #expect(Format.watts(0.03) == "0.03")
        #expect(Format.watts(0.004) == "<0.01")
        #expect(Format.watts(68) == "68.0")
        #expect(Format.watts(0) == "0.0")
        #expect(Format.rate(bytesPerSecond: 300).text == "0.3 KB/s")
        #expect(Format.rate(bytesPerSecond: 20).text == "<0.1 KB/s")
        #expect(Format.rate(bytesPerSecond: 4_200).text == "4.2 KB/s")
        #expect(Format.power(0.0004).text == "<1 mW")
        // Randomised: over a fixed-seed sweep of tiny positive values, no formatter prints a zero.
        var rng = SplitMix64(seed: 0x5167)
        for _ in 0..<2_000 {
            let v = Double(rng.next() % 1_000_000) / 1e9 + 1e-12
            for text in [Format.percent(v), Format.watts(v), Format.rate(bytesPerSecond: v * 1e3).value,
                         Format.power(v).value, Format.fixed(v, decimals: 1)] {
                #expect(Double(text) != 0, "\(v) printed as \(text)")
            }
        }
    }

    @Test func bytesUseBinaryUnits() {
        #expect(Format.bytes(18 * 1_073_741_824) == Format.Quantity(value: "18", unit: "GB"))
        #expect(Format.bytes(6_549_825_126).value == "6.1")
        #expect(Format.bytes(512 * 1_048_576) == Format.Quantity(value: "512", unit: "MB"))
        #expect(Format.bytes(900) == Format.Quantity(value: "900", unit: "B"))
    }

    @Test func ratesUseDecimalUnits() {
        #expect(Format.rate(bytesPerSecond: 4_204_019) == Format.Quantity(value: "4.2", unit: "MB/s"))
        #expect(Format.rate(bytesPerSecond: 12_400) == Format.Quantity(value: "12", unit: "KB/s"))
        #expect(Format.rate(bytesPerSecond: 0) == Format.Quantity(value: "0", unit: "KB/s"))
    }

    @Test func aValueThatRoundsUpToTheNextUnitUsesIt() {
        #expect(Format.bytes(1_073_741_823) == Format.Quantity(value: "1", unit: "GB"))          // never "1024 MB"
        #expect(Format.bytes(1_048_575) == Format.Quantity(value: "1", unit: "MB"))              // never "1024 KB"
        #expect(Format.bytes(1_099_511_627_775) == Format.Quantity(value: "1", unit: "TB"))      // never "1024 GB"
        #expect(Format.bytes(1_073_741_824 - 1_048_576) == Format.Quantity(value: "1023", unit: "MB"))
        #expect(Format.diskBytes(999_700_000) == Format.Quantity(value: "1", unit: "GB"))        // never "1000 MB"
        #expect(Format.diskBytes(999_700) == Format.Quantity(value: "1", unit: "MB"))
        #expect(Format.diskBytes(999_700_000_000) == Format.Quantity(value: "1", unit: "TB"))
        #expect(Format.diskBytes(999_400_000) == Format.Quantity(value: "999", unit: "MB"))
        #expect(Format.rate(bytesPerSecond: 999_700) == Format.Quantity(value: "1", unit: "MB/s"))   // never "1000 KB/s"
        #expect(Format.rate(bytesPerSecond: 999_700_000) == Format.Quantity(value: "1", unit: "GB/s"))
        #expect(Format.rate(bytesPerSecond: 999_400) == Format.Quantity(value: "999", unit: "KB/s"))
    }

    @Test func powerUsesMilliwattsBelowOneWatt() {
        #expect(Format.power(14.23) == Format.Quantity(value: "14.2", unit: "W"))
        #expect(Format.power(1) == Format.Quantity(value: "1.0", unit: "W"))
        #expect(Format.power(0.0213) == Format.Quantity(value: "21", unit: "mW"))
        #expect(Format.power(0.9996) == Format.Quantity(value: "1.0", unit: "W"))   // never "1000 mW"
        #expect(Format.power(0.9994) == Format.Quantity(value: "999", unit: "mW"))
        #expect(Format.power(123.6) == Format.Quantity(value: "124", unit: "W"))
        #expect(Format.power(99.96) == Format.Quantity(value: "100", unit: "W"))    // never "100.0 W"
        #expect(Format.power(99.94) == Format.Quantity(value: "99.9", unit: "W"))
        #expect(Format.megabytesPerSecond(99_960_000) == "100")                     // never "100.0"
        #expect(Format.megabytesPerSecond(99_940_000) == "99.9")
        #expect(Format.megabytesPerSecond(4_204_019) == "4.2")
        #expect(Format.power(-1).value == "—")
        #expect(Format.power(.nan).value == "—")
    }

    @Test func duration() {
        #expect(Format.duration(seconds: 18_600) == "5 h 10 m")
        #expect(Format.duration(seconds: 275_000) == "3 d 4 h")
        #expect(Format.duration(seconds: 125) == "2 m")
        #expect(Format.duration(seconds: 40) == "40 s")
        // A huge finite value is a very long time, not a trap; what is not a time is a dash.
        #expect(Format.duration(seconds: 1e300) == Format.duration(seconds: 1e15))
        #expect(Format.duration(seconds: .greatestFiniteMagnitude).hasSuffix(" h"))
        #expect(Format.duration(seconds: .infinity) == "—")
        #expect(Format.duration(seconds: -1) == "—")
    }
}

@Suite struct DefinitionsTests {
    /// docs/ARCHITECTURE.md carries `FigureDefinition.markdownTable` word for word. To update
    /// the document after changing a definition: `SIGHTGLASS_WRITE_DEFINITIONS=1 swift test --filter DefinitionsTests`.
    @Test func architectureDocumentCarriesTheTable() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("docs/ARCHITECTURE.md")
        var text = try String(contentsOf: url, encoding: .utf8)
        let header = "| Figure | Unit"
        let start = try #require(text.range(of: header))
        let end = text.range(of: "\n\n", range: start.lowerBound..<text.endIndex)?.lowerBound ?? text.endIndex
        let current = String(text[start.lowerBound..<end])
        if ProcessInfo.processInfo.environment["SIGHTGLASS_WRITE_DEFINITIONS"] != nil, current != FigureDefinition.markdownTable {
            text.replaceSubrange(start.lowerBound..<end, with: FigureDefinition.markdownTable)
            try text.write(to: url, atomically: true, encoding: .utf8)
            return
        }
        #expect(current == FigureDefinition.markdownTable, "docs/ARCHITECTURE.md is out of step with FigureDefinition.all")
    }

    /// Every definition states a unit, a window, a clock, a rounding and a source.
    @Test func everyDefinitionIsComplete() {
        for f in FigureDefinition.all {
            #expect(![f.unit, f.window, f.clock, f.rounding, f.source].contains { $0.isEmpty }, "\(f.name) is incomplete")
        }
        #expect(Set(FigureDefinition.all.map(\.name)).count == FigureDefinition.all.count)
    }

    @Test func diskSpaceUsesDecimalUnitsLikeFinder() {
        #expect(Format.diskBytes(494_384_795_648) == Format.Quantity(value: "494", unit: "GB"))
        #expect(Format.diskBytes(80_447_119_360) == Format.Quantity(value: "80.4", unit: "GB"))
        #expect(Format.diskBytes(2_000_000_000_000) == Format.Quantity(value: "2", unit: "TB"))
        #expect(Format.bytes(19_327_352_832) == Format.Quantity(value: "18", unit: "GB"))   // memory stays binary
    }
}

/// A small seeded generator so randomised tests repeat exactly.
struct SplitMix64 {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// Audit D13: dates in the JSON carry sub-second precision, and read back exactly.
@Suite struct JSONOutputTests {
    @Test func timestampsHaveMicroseconds() {
        let date = Date(timeIntervalSince1970: 1_795_852_664.348_576)
        #expect(JSONOutput.timestamp(date) == "2026-11-28T07:57:44.348576Z")
        let back = try! #require(JSONOutput.date(JSONOutput.timestamp(date)))
        #expect(abs(back.timeIntervalSince1970 - date.timeIntervalSince1970) < 2e-6)
        #expect(JSONOutput.timestamp(Date(timeIntervalSince1970: 1_795_852_664.999_999_7)) == "2026-11-28T07:57:45.000000Z")
        #expect(JSONOutput.date("2026-11-28T07:57:44Z") != nil)
        #expect(JSONOutput.date("2026-11-28T07:57:44.Z") == nil)
    }

    @Test func encoderWritesFractionalSeconds() throws {
        struct Stamp: Encodable { var at: Date }
        let data = try JSONOutput.encoder().encode(Stamp(at: Date(timeIntervalSince1970: 1_795_852_664.5)))
        #expect(String(decoding: data, as: UTF8.self).contains("44.500000Z"))
    }
}
