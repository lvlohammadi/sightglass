import Foundation
import Observation
import SwiftUI
import SightglassEngine

/// One owner in a replayed frame.
struct RewindOwner: Sendable, Equatable, Identifiable {
    var id: String
    var name: String
    /// CPU as cores busy over the owner interval that holds the frame.
    var cores: Double
}

/// The whole machine at one replayed step, from stored history.
struct RewindFrame: Sendable, Equatable {
    var time: Date
    var width: TimeInterval
    /// Share of all cores, 0...1.
    var cpu: Reading<Double>
    var memoryUsedBytes: Reading<UInt64>
    var powerWatts: Reading<Double>
    var networkInBytesPerSecond: Reading<Double>
    var owners: [RewindOwner]
}

/// Where replayed frames come from. The history adapter pages through `ReplayCursor`'s
/// queries; tests give fixed frames.
protocol RewindSource: Sendable {
    func hasHistory(in range: DateInterval) async throws -> Bool
    /// Every frame that starts in `range`, in time order.
    func frames(in range: DateInterval) async throws -> [RewindFrame]
}

/// The one playhead panels and the Timeline observe. `time == nil` means live.
@MainActor @Observable
final class RewindPlayhead {
    static let shared = RewindPlayhead()

    private(set) var time: Date?
    private(set) var frame: RewindFrame?

    var isRewinding: Bool { time != nil }

    func show(_ frame: RewindFrame?, at time: Date) {
        self.time = time
        self.frame = frame
    }

    func goLive() {
        time = nil
        frame = nil
    }
}

/// Replays the last hour of the machine at ×30 or ×120.
///
/// Frames are read a page (five minutes of history) at a time, never one query per frame. While
/// playing, a 10 Hz task moves the playhead by the measured elapsed time × speed; it exists only
/// while playing, so a stopped Rewind costs nothing.
@MainActor @Observable
final class RewindModel {
    enum Phase: Equatable {
        case idle
        case loading
        /// Nothing was recorded in the range.
        case noHistory
        case paused
        case playing
        case unavailable(String)
    }

    enum Speed: Int, CaseIterable, Sendable {
        case x30 = 30
        case x120 = 120
        var label: String { "×\(rawValue)" }
    }

    private(set) var phase: Phase = .idle
    var speed: Speed = .x30
    private(set) var range: DateInterval?
    private(set) var position: Date?
    private(set) var frame: RewindFrame?

    @ObservationIgnored let playhead: RewindPlayhead
    @ObservationIgnored private let source: any RewindSource
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored let length: TimeInterval
    @ObservationIgnored let page: TimeInterval
    @ObservationIgnored let tick: Duration
    @ObservationIgnored private var buffer: [RewindFrame] = []
    @ObservationIgnored private var loadedThrough: Date?
    @ObservationIgnored private var timer: Task<Void, Never>?
    /// Pages read so far; a test checks there is no query per frame.
    @ObservationIgnored private(set) var pagesRead = 0

    init(source: any RewindSource, playhead: RewindPlayhead = .shared, length: TimeInterval = 3_600, page: TimeInterval = 300,
         tick: Duration = .milliseconds(100), now: @escaping @Sendable () -> Date = { Date() }) {
        self.source = source; self.playhead = playhead; self.length = length; self.page = page; self.tick = tick; self.now = now
    }

    /// 0...1 through the range.
    var progress: Double {
        guard let range, let position, range.duration > 0 else { return 0 }
        return min(1, max(0, position.timeIntervalSince(range.start) / range.duration))
    }

    /// Whether the pacing task exists (only while playing).
    var isTimerRunning: Bool { timer != nil }

    /// Picks the last hour, checks it has history and reads the first page.
    func prepare() async {
        pause()
        let end = now()
        let range = DateInterval(start: end.addingTimeInterval(-length), end: end)
        self.range = range
        buffer = []
        loadedThrough = range.start
        phase = .loading
        do {
            guard try await source.hasHistory(in: range) else {
                phase = .noHistory
                return
            }
            try await load(through: range.start.addingTimeInterval(page))
            position = buffer.first?.time ?? range.start
            publish()
            phase = .paused
        } catch {
            phase = .unavailable((error as? LocalizedError)?.errorDescription ?? String(describing: error))
        }
    }

    func play() {
        guard timer == nil else { return }
        guard phase == .paused else {
            if phase == .idle { Task { await prepare(); play() } }
            return
        }
        if let range, let position, position >= range.end { self.position = range.start; buffer = []; loadedThrough = range.start }
        phase = .playing
        timer = Task { [weak self] in
            var last = ContinuousClock.now
            while !Task.isCancelled {
                guard let tick = self?.tick else { return }
                try? await Task.sleep(for: tick)
                let now = ContinuousClock.now
                let elapsed = now - last
                last = now
                let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
                guard let self else { return }
                await self.advance(by: seconds * Double(self.speed.rawValue))
            }
        }
    }

    func pause() {
        timer?.cancel()
        timer = nil
        if phase == .playing { phase = .paused }
    }

    func togglePlay() { phase == .playing ? pause() : play() }

    /// The keys Rewind answers while it has focus.
    enum Key: Sendable, Equatable {
        case space, left, right

        init?(_ key: KeyEquivalent) {
            switch key {
            case .space: self = .space
            case .leftArrow: self = .left
            case .rightArrow: self = .right
            default: return nil
            }
        }
    }

    /// Space plays and pauses (preparing the last hour first when nothing is loaded); the arrow
    /// keys step one recorded frame back or forward, paused.
    func handle(_ key: Key) async {
        switch key {
        case .space:
            if phase == .idle || phase == .noHistory {
                await prepare()
                play()
            } else {
                togglePlay()
            }
        case .left: await step(-1)
        case .right: await step(1)
        }
    }

    /// Leaves Rewind: stops and gives the playhead back to live.
    func stop() {
        pause()
        playhead.goLive()
        phase = range == nil ? .idle : .paused
    }

    /// Moves one recorded frame forward or back, paused.
    func step(_ direction: Int) async {
        pause()
        guard let position else { return }
        if direction > 0 {
            if let next = buffer.first(where: { $0.time > position }) {
                await move(to: next.time)
            } else {
                await advance(by: frame?.width ?? 1)
            }
        } else if let previous = buffer.last(where: { $0.time < position }) {
            await move(to: previous.time)
        }
    }

    /// Jumps to a fraction of the range.
    func seek(to fraction: Double) async {
        guard let range else { return }
        let target = range.start.addingTimeInterval(range.duration * min(1, max(0, fraction)))
        // An empty buffer does not mean nothing was read: after a recorded gap longer than a page
        // (the Mac asleep) it is empty while reading has gone far ahead, so compare with that.
        if target < (buffer.first?.time ?? loadedThrough ?? range.start) {
            buffer = []
            loadedThrough = target
        }
        await move(to: target)
    }

    /// Advances the playhead by history seconds; reads pages ahead as it goes.
    func advance(by seconds: Double) async {
        guard let position else { return }
        await move(to: position.addingTimeInterval(seconds))
    }

    private func move(to target: Date) async {
        guard let range else { return }
        let clamped = min(max(target, range.start), range.end)
        do {
            try await load(through: min(range.end, clamped.addingTimeInterval(page / 2)))
        } catch {
            phase = .unavailable((error as? LocalizedError)?.errorDescription ?? String(describing: error))
            pause()
            return
        }
        position = clamped
        // Keep a page behind the playhead for stepping back; drop the rest.
        let keepFrom = clamped.addingTimeInterval(-page)
        if let firstKept = buffer.firstIndex(where: { $0.time >= keepFrom }), firstKept > 0 { buffer.removeFirst(firstKept) }
        publish()
        if clamped >= range.end { pause() }
    }

    private func load(through target: Date) async throws {
        guard let range else { return }
        while let from = loadedThrough, from < target, from < range.end {
            let to = min(range.end, from.addingTimeInterval(page))
            let frames = try await source.frames(in: DateInterval(start: from, end: to))
            pagesRead += 1
            buffer += frames.filter { f in buffer.last.map { f.time > $0.time } ?? true }
            loadedThrough = to
        }
    }

    /// Shows fixed frames paused at `position`, without reading anything; for previews and renders.
    func showPreview(_ frames: [RewindFrame], range: DateInterval, at position: Date) {
        pause()
        self.range = range
        buffer = frames
        loadedThrough = range.end
        self.position = position
        publish()
        phase = .paused
    }

    /// Shows the "no history" state; for previews and renders.
    func showNoHistory(range: DateInterval) {
        self.range = range
        phase = .noHistory
    }

    /// The frame on screen: the last one that starts at or before the playhead.
    private func publish() {
        guard let position else { return }
        var low = 0, high = buffer.count
        while low < high {
            let mid = (low + high) / 2
            if buffer[mid].time <= position { low = mid + 1 } else { high = mid }
        }
        frame = low > 0 ? buffer[low - 1] : nil
        playhead.show(frame, at: position)
    }
}
