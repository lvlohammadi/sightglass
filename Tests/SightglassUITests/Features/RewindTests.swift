import Foundation
import SightglassEngine
@testable import SightglassUI
import Testing

/// Counts reads so a test can check pages, not frames, are queried.
final class RewindCountingSource: RewindSource, @unchecked Sendable {
    let base: StaticRewindSource
    private let lock = NSLock()
    private var _reads = 0
    var reads: Int { lock.withLock { _reads } }
    init(frames: [RewindFrame]) { base = StaticRewindSource(frames: frames) }
    func hasHistory(in range: DateInterval) async throws -> Bool { try await base.hasHistory(in: range) }
    func frames(in range: DateInterval) async throws -> [RewindFrame] {
        lock.withLock { _reads += 1 }
        return try await base.frames(in: range)
    }
}

@MainActor
@Suite struct RewindTests {
    func model(_ frames: [RewindFrame] = RewindPreview.frames()) -> (RewindModel, RewindCountingSource, RewindPlayhead) {
        let source = RewindCountingSource(frames: frames)
        let playhead = RewindPlayhead()
        let end = RewindPreview.end
        return (RewindModel(source: source, playhead: playhead, now: { end }), source, playhead)
    }

    @Test func noHistoryIsAStateNotZero() async {
        let (model, _, playhead) = model([])
        await model.prepare()
        #expect(model.phase == .noHistory)
        #expect(model.frame == nil)
        #expect(!playhead.isRewinding)
    }

    @Test func replaysAnHourInPagesNotFrames() async {
        let (model, source, playhead) = model()
        await model.prepare()
        #expect(model.phase == .paused)
        #expect(model.frame?.time == RewindPreview.range.start)
        // Thirty minutes of history at ×120 in 15 s of ticks of 0.1 s: 150 ticks of 12 s each.
        for _ in 0..<150 { await model.advance(by: 12) }
        #expect(model.position == RewindPreview.range.start.addingTimeInterval(1_800))
        #expect(model.frame?.time == RewindPreview.range.start.addingTimeInterval(1_800))
        #expect(source.reads <= 8)          // 1 800 frames read in 5-minute pages
        #expect(playhead.time == model.position)
        #expect(playhead.frame == model.frame)
    }

    @Test func showsTheFrameAtTheBuildSpike() async {
        let (model, _, _) = model()
        await model.prepare()
        await model.seek(to: 1_250.0 / 3_600)
        #expect(model.frame?.cpu == .measured(0.71))
        #expect(model.frame?.owners.first?.name == "swift-build")
    }

    @Test func seeksBackAcrossARecordedGap() async {
        // Recorded for ten minutes, asleep for forty, recorded for the last ten.
        let frames = RewindPreview.frames().filter {
            let second = $0.time.timeIntervalSince(RewindPreview.range.start)
            return second < 600 || second >= 3_000
        }
        let (model, _, _) = model(frames)
        await model.prepare()
        await model.seek(to: 0.875)
        #expect(model.frame?.time == RewindPreview.range.start.addingTimeInterval(3_150))
        // Into the gap: nothing was recorded there, and nothing is buffered.
        await model.seek(to: 0.5)
        #expect(model.frame == nil)
        // Back before the gap: the frames recorded there are read again.
        await model.seek(to: 0.125)
        #expect(model.position == RewindPreview.range.start.addingTimeInterval(450))
        #expect(model.frame?.time == RewindPreview.range.start.addingTimeInterval(450))
    }

    @Test func stepsOneFrameAndPauses() async {
        let (model, _, _) = model()
        await model.prepare()
        await model.step(1)
        await model.step(1)
        #expect(model.position == RewindPreview.range.start.addingTimeInterval(2))
        await model.step(-1)
        #expect(model.position == RewindPreview.range.start.addingTimeInterval(1))
        #expect(model.phase == .paused)
        #expect(!model.isTimerRunning)
    }

    @Test func timerExistsOnlyWhilePlayingAndEndPauses() async throws {
        let (model, _, playhead) = model()
        await model.prepare()
        #expect(!model.isTimerRunning)
        model.speed = .x120
        model.play()
        #expect(model.isTimerRunning)
        #expect(model.phase == .playing)
        // Wait for the pacing task to move the playhead; on a loaded machine (CI under Thread
        // Sanitizer) the first tick can take far longer than its 0.1 s.
        let start = RewindPreview.range.start
        var waited = 0
        while (model.position?.timeIntervalSince(start) ?? 0) == 0, waited < 200 {
            try await Task.sleep(for: .milliseconds(50))
            waited += 1
        }
        model.pause()
        #expect(!model.isTimerRunning)
        let moved = model.position?.timeIntervalSince(start) ?? 0
        #expect(moved > 0)                  // a tick moves the playhead by elapsed time × 120
        await model.seek(to: 1)
        #expect(model.phase == .paused)
        model.stop()
        #expect(!playhead.isRewinding)
        #expect(!model.isTimerRunning)
    }

    @Test func spacePlaysAndPausesAndArrowsStep() async {
        let (model, _, _) = model()
        #expect(RewindModel.Key(.space) == .space && RewindModel.Key(.leftArrow) == .left && RewindModel.Key(.rightArrow) == .right)
        #expect(RewindModel.Key("x") == nil)
        await model.handle(.space)                 // from idle: loads the hour and plays
        #expect(model.phase == .playing)
        #expect(model.isTimerRunning)
        await model.handle(.space)
        #expect(model.phase == .paused)
        #expect(!model.isTimerRunning)
        let start = model.position
        await model.handle(.right)
        await model.handle(.right)
        await model.handle(.left)
        #expect(model.position == start.map { $0.addingTimeInterval(1) })
        #expect(model.phase == .paused)
    }

    @Test func unavailableSourceShowsTheReason() async {
        let model = RewindModel(source: UnavailableRewindSource(reason: "No recorded history yet"), playhead: RewindPlayhead())
        await model.prepare()
        guard case .unavailable(let reason) = model.phase else {
            Issue.record("expected unavailable, got \(model.phase)")
            return
        }
        #expect(reason.contains("No recorded history yet"))
        // The reason as a person reads it, not the error's type and fields.
        #expect(reason == "No recorded history yet")
    }
}
