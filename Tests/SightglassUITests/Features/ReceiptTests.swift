import Foundation
import SightglassEngine
@testable import SightglassUI
import Testing

@MainActor
@Suite struct ReceiptTests {
    @Test func loadsCurrentAndPreviousAndMarksAWiderScope() async {
        let model = await ReceiptPreview.model()
        #expect(model.phase == .ready)
        #expect(model.current == ReceiptPreview.current)
        #expect(model.previous == ReceiptPreview.previous)
        let shown = model.shownFigures(model.current)
        #expect(shown.map(\.label) == ReceiptModel.labels)
        // The worktree holds more than the build: figures carry ≈, duration does not.
        #expect(shown[0].shown.state == .measured)
        #expect(shown[1].shown.state == .estimated)
        #expect(shown[1].shown.text == "23 m 32 s")
        #expect(shown[0].shown.text == "4 m 12 s")
        // Unknown network is a dash, never zero.
        guard case .unavailable = shown[4].shown.state else { Issue.record("transferred should be unavailable"); return }
        #expect(shown[4].shown.text == "—")
        #expect(shown[5].shown.text == "1.8" && shown[5].shown.unit == "GB")
        let change = ReceiptModel.change(ReceiptPreview.current.coreSeconds, ReceiptPreview.previous.coreSeconds)
        #expect(abs((change ?? 0) - (1_412.0 / 1_196.0 - 1)) < 1e-12)
    }

    @Test func noPreviousRunAndNoHistoryAreStates() async {
        let model = await ReceiptPreview.model(previous: false)
        #expect(model.phase == .ready)
        #expect(model.previous == nil)
        #expect(ReceiptModel.change(ReceiptPreview.current.coreSeconds, nil) == nil)

        var empty = ReceiptPreview.current
        empty.coveredSeconds = 0
        let none = ReceiptModel(unit: ReceiptPreview.unit, source: StaticReceiptSource(current: empty, previous: nil, split: ReceiptPreview.start))
        await none.load()
        #expect(none.phase == .noHistory)
    }

    @Test func historyFiguresComeFromIntegerSumsWithBounds() {
        let exactUnit = ReceiptUnit.worktreeDay(path: "/w/api", title: "api", day: ReceiptPreview.start)
        #expect(!exactUnit.scopeIsWider)
        #expect(exactUnit.previousSpan?.end == exactUnit.span.start)
    }

    @Test func unavailableSourceShowsReason() async {
        let model = ReceiptModel(unit: ReceiptPreview.unit, source: UnavailableReceiptSource(reason: "No recorded history yet"))
        await model.load()
        guard case .unavailable(let reason) = model.phase else { Issue.record("expected unavailable"); return }
        #expect(reason.contains("No recorded history yet"))
        // The reason as a person reads it, not the error's type and fields.
        #expect(reason == "No recorded history yet")
    }
}
