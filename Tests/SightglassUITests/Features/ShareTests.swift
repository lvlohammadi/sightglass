import AppKit
import Foundation
import SightglassEngine
import SightglassHistory
@testable import SightglassUI
import Testing

private struct FixedShareSource: ShareSource {
    let moment: ShareMoment?
    func moment(for range: DateInterval) async throws -> ShareMoment? { moment }
}

@MainActor
@Suite struct ShareTests {
    let range = DateInterval(start: Date(timeIntervalSince1970: 1_800_000_000), duration: 3_600)

    @Test func jsonCarriesRangeOwnersAndNumbersAndCanHideNames() async throws {
        let model = ShareMomentModel(range: range, source: FixedShareSource(moment: SharePreview.moment()))
        await model.load()
        #expect(model.phase == .ready)
        let json = try model.data(.json)
        let decoded = try JSONDecoder.iso.decode(ShareMoment.self, from: json)
        #expect(decoded == SharePreview.moment())
        model.hideNames = true
        let hidden = try String(decoding: model.data(.json), as: UTF8.self)
        #expect(!hidden.contains("swift-build") && !hidden.contains("Xcode"))
        #expect(hidden.contains("\"share\""))
    }

    @Test func imageIsAPNGAndExportCostIsSmall() async throws {
        let model = ShareMomentModel(moment: SharePreview.moment())
        let start = ContinuousClock.now
        let png = try model.data(.image, scheme: .dark)
        let json = try model.data(.json)
        let elapsed = ContinuousClock.now - start
        #expect(png.starts(with: [0x89, 0x50, 0x4E, 0x47]))
        let image = try #require(NSBitmapImageRep(data: png))
        #expect(image.pixelsWide == 1_040)              // the 520 pt card at 2×
        print("SHARE-EXPORT-COST png \(png.count) B, json \(json.count) B, \(elapsed)")
        // Hosted CI runners (CI=true) are shared virtual machines a few times slower (2.6 s seen),
        // as in MenuBarCostTests: the budget holds on a Mac, the runner only checks it is bounded.
        let budget: Duration = ProcessInfo.processInfo.environment["CI"] == "true" ? .seconds(10) : .seconds(2)
        #expect(elapsed < budget)
    }

    @Test func noHistoryAndUnavailableAreStates() async {
        let none = ShareMomentModel(range: range, source: FixedShareSource(moment: nil))
        await none.load()
        #expect(none.phase == .noHistory)
        #expect(throws: (any Error).self) { try none.data(.json) }
        let broken = ShareMomentModel(range: range, source: UnavailableShareSource(reason: "No recorded history yet"))
        await broken.load()
        guard case .unavailable(let reason) = broken.phase else { Issue.record("expected unavailable"); return }
        // The reason as a person reads it, not the error's type and fields.
        #expect(reason == "No recorded history yet")
    }

    @Test func historyMomentTracesToStoredSums() async throws {
        let history = InMemoryHistory()
        for second in 0..<600 {
            await history.record(VitalsSample(time: range.start.addingTimeInterval(Double(second) + 0.5), durationNanoseconds: 1_000_000_000,
                                              values: [SeriesValue(.cpuTotal, 5_500_000_000), SeriesValue(.systemEnergy, 10_000_000_000)]))
        }
        let moment = try #require(try await HistoryShareSource(reader: history, cores: 11).moment(for: DateInterval(start: range.start, duration: 600)))
        #expect(moment.cpu.allSatisfy { abs($0.average - 0.5) < 1e-12 })
        #expect(moment.figures.first { $0.label == "Core time" }?.text == "55 m")       // 600 s × 5.5 cores
        #expect(moment.figures.first { $0.label == "Energy" }?.text == "1.7")          // 6 kJ = 1.67 Wh
        #expect(try await HistoryShareSource(reader: history, cores: 11).moment(for: DateInterval(start: range.end, duration: 600)) == nil)
    }

    @Test func receiptBecomesAMomentWithoutUnknownFigures() {
        let moment = ShareMoment.receipt(ReceiptPreview.loaded())
        #expect(moment.title == "Build: swift build -c release")
        #expect(!moment.figures.contains { $0.label == "Transferred" })
        #expect(moment.figures.first { $0.label == "Core time" }?.estimated == true)
        #expect(moment.figures.first { $0.label == "Duration" }?.text == "4 m 12 s")
    }
}

extension JSONDecoder {
    static var iso: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }
}
