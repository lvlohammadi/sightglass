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
        #expect(Format.percent(0.004) == "0")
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

    @Test func powerUsesMilliwattsBelowOneWatt() {
        #expect(Format.power(14.23) == Format.Quantity(value: "14.2", unit: "W"))
        #expect(Format.power(1) == Format.Quantity(value: "1.0", unit: "W"))
        #expect(Format.power(0.0213) == Format.Quantity(value: "21", unit: "mW"))
        #expect(Format.power(0.9996) == Format.Quantity(value: "1000", unit: "mW"))
        #expect(Format.power(123.6) == Format.Quantity(value: "124", unit: "W"))
        #expect(Format.power(-1).value == "—")
        #expect(Format.power(.nan).value == "—")
    }

    @Test func duration() {
        #expect(Format.duration(seconds: 18_600) == "5 h 10 m")
        #expect(Format.duration(seconds: 275_000) == "3 d 4 h")
        #expect(Format.duration(seconds: 125) == "2 m")
        #expect(Format.duration(seconds: 40) == "40 s")
    }
}

@Suite struct DefinitionsTests {
    /// docs/ARCHITECTURE.md lists every figure the code defines.
    @Test func architectureDocumentListsEveryFigure() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("docs/ARCHITECTURE.md")
        let text = try String(contentsOf: url, encoding: .utf8)
        for figure in FigureDefinition.all {
            #expect(text.contains("| \(figure.name) |"), "docs/ARCHITECTURE.md is missing \(figure.name)")
        }
    }

    @Test func diskSpaceUsesDecimalUnitsLikeFinder() {
        #expect(Format.diskBytes(494_384_795_648) == Format.Quantity(value: "494", unit: "GB"))
        #expect(Format.diskBytes(80_447_119_360) == Format.Quantity(value: "80.4", unit: "GB"))
        #expect(Format.diskBytes(2_000_000_000_000) == Format.Quantity(value: "2", unit: "TB"))
        #expect(Format.bytes(19_327_352_832) == Format.Quantity(value: "18", unit: "GB"))   // memory stays binary
    }
}
