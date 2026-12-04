import Foundation
import Observation
import SightglassEngine
import SightglassHistory
import SightglassInsights

/// A timeline range (DESIGN 8.2: 1 h to 90 d) with the step it asks history for.
enum TimelineRange: String, CaseIterable, Identifiable, Sendable {
    case hour = "1 h", sixHours = "6 h", day = "24 h", week = "7 d", month = "30 d", quarter = "90 d"
    var id: String { rawValue }

    var length: TimeInterval {
        switch self {
        case .hour: 3_600
        case .sixHours: 6 * 3_600
        case .day: 86_400
        case .week: 7 * 86_400
        case .month: 30 * 86_400
        case .quarter: 90 * 86_400
        }
    }

    /// The step asked for; history answers with coarser buckets where it kept less.
    var step: TimeInterval {
        switch self {
        case .hour: 10
        case .sixHours: 60
        case .day: 300
        case .week: 1_800
        case .month: 3 * 3_600
        case .quarter: 12 * 3_600
        }
    }

    /// The same range one period earlier, for the comparison line; none beyond 30 days.
    var comparePeriod: TimeInterval? { self == .quarter ? nil : length }

    /// How often the open area refreshes: never faster than one step, at least every 10 s.
    var refresh: Duration { .seconds(max(10, step)) }
}

/// One drawn step of a lane, already placed: x from 0 to 1 across the range, y from 0 to 1 of
/// the lane's ceiling. Shapes draw these without knowing about time or units.
struct LanePoint: Equatable, Sendable {
    var start: Date
    var width: TimeInterval
    var x0: Double
    var x1: Double
    var value: Double
    var low: Double
    var high: Double
    var y: Double
    var yLow: Double
    var yHigh: Double
    var estimated: Bool
}

/// One lane of the timeline.
struct Lane: Identifiable, Equatable, Sendable {
    enum Kind: String, Sendable { case cpu, memory, energy, network, temperature }
    var kind: Kind
    var title: String
    var unit: FactUnit
    /// The main series, in time order; gaps are where consecutive points do not touch.
    var points: [LanePoint]
    /// A second series drawn under the first (swap under memory, sent under received).
    var secondary: [LanePoint]
    /// CPU only: the top owners stacked, each a series of cumulative tops (0...1).
    var stack: [StackLayer]
    /// The previous period, moved onto this range (dotted).
    var compare: [LanePoint]
    var ceiling: Double
    /// The widest bucket history answered with, in seconds.
    var coarsestStep: TimeInterval
    /// The usual range on this Mac (DESIGN 15.4), drawn behind the line; empty without enough history.
    var band: [BandStep] = []
    var id: String { kind.rawValue }
    var isEmpty: Bool { points.isEmpty && stack.isEmpty }
}

/// One owner layer of the CPU lane: its tops (cumulative with the layers below) per step.
struct StackLayer: Equatable, Sendable, Identifiable {
    var owner: Owner?
    var name: String
    var tops: [LanePoint]
    var id: String { owner.map { "\($0.id.kind.rawValue):\($0.id.key)" } ?? "other" }
}

/// A marker on the axis.
struct AxisMarker: Equatable, Sendable, Identifiable {
    var time: Date
    var x: Double
    var kind: MarkerKind
    var label: String
    var id: String { "\(time.timeIntervalSince1970)-\(kind.rawValue)-\(label)" }
}

/// A stretch with no recording.
struct AxisGap: Equatable, Sendable {
    var x0: Double
    var x1: Double
    var reason: GapReason
}

/// Everything one load of the timeline produced.
struct TimelineData: Equatable, Sendable {
    var range: DateInterval
    var step: TimeInterval
    var lanes: [Lane]
    var gaps: [AxisGap]
    var markers: [AxisMarker]
    var events: [Marker]
    /// CPU owners by step, for "who was using the Mac at the playhead".
    var owners: StackedOwners?
    /// True when nothing at all was recorded in the range.
    var isEmpty: Bool { lanes.allSatisfy(\.isEmpty) }
}

/// The summary of a dragged stretch (DESIGN 7.1.1, "Selecting a stretch").
struct StretchSummary: Equatable, Sendable {
    var range: TimeRange
    var cpuAverage: Fact?
    var cpuPeak: Fact?
    var coreTime: Fact?
    var leadingOwner: (name: String, share: Double)?
    var energy: Fact?
    var traffic: Fact?
    var memoryPeak: Fact?
    var hottest: Fact?

    static func == (a: StretchSummary, b: StretchSummary) -> Bool {
        a.range == b.range && a.cpuAverage == b.cpuAverage && a.cpuPeak == b.cpuPeak && a.coreTime == b.coreTime
            && a.leadingOwner?.name == b.leadingOwner?.name && a.leadingOwner?.share == b.leadingOwner?.share
            && a.energy == b.energy && a.traffic == b.traffic && a.memoryPeak == b.memoryPeak && a.hottest == b.hottest
    }
}

/// Where a load stands. An unknown value is never shown as zero, not even while loading.
enum AreaPhase: Equatable, Sendable {
    case loading
    case ready
    case empty(String)
    case unavailable(String)
    case stale(since: Date)
}

/// Pure placement and arithmetic for the timeline, so it is tested without views.
enum TimelineMath {
    static func fraction(_ t: Date, in range: DateInterval) -> Double {
        guard range.duration > 0 else { return 0 }
        return min(1, max(0, t.timeIntervalSince(range.start) / range.duration))
    }

    static func place(_ points: [SeriesPoint], range: DateInterval, ceiling: Double, scale: Double = 1) -> [LanePoint] {
        points.map { p in
            let c = ceiling > 0 ? ceiling : 1
            return LanePoint(start: p.start, width: p.width, x0: fraction(p.start, in: range), x1: fraction(p.end, in: range),
                             value: p.average * scale, low: p.minimum * scale, high: p.maximum * scale,
                             y: min(1, p.average * scale / c), yLow: min(1, p.minimum * scale / c), yHigh: min(1, p.maximum * scale / c),
                             estimated: p.estimated)
        }
    }

    /// A ceiling with headroom: the highest value rounded up, never zero.
    static func ceiling(_ values: [Double], floor: Double) -> Double {
        let top = values.max() ?? 0
        return max(floor, top * 1.1)
    }

    /// Sums two series step by step (received + sent), keeping only steps both have or either has.
    static func sum(_ a: [SeriesPoint], _ b: [SeriesPoint]) -> [SeriesPoint] {
        var byStart: [Date: SeriesPoint] = [:]
        for p in a + b {
            if var e = byStart[p.start] {
                e.average += p.average; e.maximum += p.maximum; e.minimum += p.minimum
                e.estimated = e.estimated || p.estimated
                byStart[p.start] = e
            } else {
                byStart[p.start] = p
            }
        }
        return byStart.values.sorted { $0.start < $1.start }
    }

    /// Stack layers: each layer's top is its value plus every layer below it (as a share of `ceiling`).
    static func stack(_ stacked: StackedOwners, range: DateInterval, ceiling: Double, layers: Int) -> [StackLayer] {
        let names = stacked.owners.prefix(layers)
        var out: [StackLayer] = []
        var below = Array(repeating: 0.0, count: stacked.points.count)
        func layer(_ owner: Owner?, name: String, value: (StackedPoint) -> Double) -> StackLayer {
            var tops: [LanePoint] = []
            for (i, p) in stacked.points.enumerated() {
                let v = value(p)
                below[i] += v
                let y = min(1, below[i] / max(ceiling, 1e-9))
                tops.append(LanePoint(start: p.start, width: p.width, x0: fraction(p.start, in: range),
                                      x1: fraction(p.start.addingTimeInterval(p.width), in: range), value: v, low: v, high: v,
                                      y: y, yLow: y, yHigh: y, estimated: p.estimated))
            }
            return StackLayer(owner: owner, name: name, tops: tops)
        }
        for (index, owner) in names.enumerated() {
            out.append(layer(owner, name: owner.name) { index < $0.values.count ? $0.values[index] : 0 })
        }
        let shown = names.count
        out.append(layer(nil, name: String(localized: "Other")) { p in p.total - p.values.prefix(shown).reduce(0, +) })
        return out
    }

    /// The step of `points` that holds `time`, or nil in a gap.
    static func point(at time: Date, in points: [LanePoint]) -> LanePoint? {
        points.first { $0.start <= time && time < $0.start.addingTimeInterval($0.width) }
    }

    /// "1 min", "5 min", "1 h" for the honest-resolution label.
    static func stepLabel(_ seconds: TimeInterval) -> String {
        if seconds < 60 { return "\(Int(seconds.rounded())) s" }
        if seconds < 3_600 { return "\(Int((seconds / 60).rounded())) min" }
        if seconds < 86_400 { return "\(Format.trimmed(seconds / 3_600)) h" }
        return "\(Format.trimmed(seconds / 86_400)) d"
    }
}

/// Loads what the timeline shows from recorded history, for exactly the visible range.
enum TimelineLoader {
    static func load(_ history: any HistoryQuerying, range r: TimelineRange, end: Date) async throws -> TimelineData {
        let range = DateInterval(start: end.addingTimeInterval(-r.length), end: end)
        let step = r.step
        let owners = try await history.stackedOwners(.cpuTime, in: range, step: step, top: 6)
        let cpuTotal = try await history.series(.cpuTotal, in: range, step: step)
        let memory = try await history.series(.memoryUsed, in: range, step: step)
        let swap = try await history.series(.swapUsed, in: range, step: step)
        let power = try await history.series(.systemEnergy, in: range, step: step)
        let netIn = try await history.series(.networkIn, in: range, step: step)
        let netOut = try await history.series(.networkOut, in: range, step: step)
        let temperature = try await history.series(.cpuTemperature, in: range, step: step)
        let markers = try await history.markers(in: range, kinds: [.launch, .thermalChange, .finding, .clockChange, .spike, .alert, .drop])
        var compare: SeriesResult?
        if let period = r.comparePeriod {
            compare = try await history.previousPeriod(.cpuTotal, in: range, step: step, period: period)
        }

        let cpuBand = (try? await BaselineBands.load(history, .series(.cpuTotal), in: range, step: max(step, 300))) ?? []
        let memoryBand = (try? await BaselineBands.load(history, .series(.memoryUsed), in: range, step: max(step, 300))) ?? []
        func coarsest(_ series: [SeriesPoint]) -> TimeInterval { series.map(\.width).max() ?? step }

        // CPU: owners stacked, as cores; the ceiling covers the busiest step of the total.
        let cpuValues = cpuTotal.points.map(\.maximum) + owners.points.map(\.total) + [BaselineBands.top(cpuBand)]
        let cpuCeiling = TimelineMath.ceiling(cpuValues, floor: 1)
        var cpu = Lane(kind: .cpu, title: String(localized: "CPU"), unit: .cores, points: TimelineMath.place(cpuTotal.points, range: range, ceiling: cpuCeiling),
                       secondary: [], stack: owners.points.isEmpty ? [] : TimelineMath.stack(owners, range: range, ceiling: cpuCeiling, layers: 4),
                       compare: compare.map { TimelineMath.place($0.points, range: range, ceiling: cpuCeiling) } ?? [],
                       ceiling: cpuCeiling, coarsestStep: max(coarsest(cpuTotal.points), owners.points.map(\.width).max() ?? step))
        if cpu.points.isEmpty, cpu.stack.isEmpty { cpu.compare = [] }
        cpu.band = BaselineBands.place(cpuBand, range: range, ceiling: cpuCeiling)

        let memCeiling = TimelineMath.ceiling(memory.points.map(\.maximum) + swap.points.map(\.maximum) + [BaselineBands.top(memoryBand)],
                                              floor: 1_073_741_824)
        var mem = Lane(kind: .memory, title: String(localized: "Memory"), unit: .bytes,
                       points: TimelineMath.place(memory.points, range: range, ceiling: memCeiling),
                       secondary: TimelineMath.place(swap.points, range: range, ceiling: memCeiling), stack: [], compare: [],
                       ceiling: memCeiling, coarsestStep: coarsest(memory.points))
        mem.band = BaselineBands.place(memoryBand, range: range, ceiling: memCeiling)
        let powerCeiling = TimelineMath.ceiling(power.points.map(\.maximum), floor: 5)
        let energy = Lane(kind: .energy, title: String(localized: "Energy"), unit: .watts, points: TimelineMath.place(power.points, range: range, ceiling: powerCeiling),
                          secondary: [], stack: [], compare: [], ceiling: powerCeiling, coarsestStep: coarsest(power.points))
        let net = TimelineMath.sum(netIn.points, netOut.points)
        let netCeiling = TimelineMath.ceiling(net.map(\.maximum), floor: 10_000)
        let network = Lane(kind: .network, title: String(localized: "Network"), unit: .transferBytes,
                           points: TimelineMath.place(net, range: range, ceiling: netCeiling),
                           secondary: TimelineMath.place(netOut.points, range: range, ceiling: netCeiling), stack: [], compare: [],
                           ceiling: netCeiling, coarsestStep: coarsest(net))
        let tempCeiling = TimelineMath.ceiling(temperature.points.map(\.maximum), floor: 60)
        let temp = Lane(kind: .temperature, title: String(localized: "Temperature"), unit: .celsius,
                        points: TimelineMath.place(temperature.points, range: range, ceiling: tempCeiling),
                        secondary: [], stack: [], compare: [], ceiling: tempCeiling, coarsestStep: coarsest(temperature.points))

        var gaps = cpuTotal.gaps.map { AxisGap(x0: TimelineMath.fraction($0.start, in: range), x1: TimelineMath.fraction($0.end, in: range), reason: $0.reason) }
        // Before the first sample in the range nothing was recorded, whether or not a gap says so.
        let firstStart = ([cpuTotal.points.first?.start, memory.points.first?.start, owners.points.first?.start].compactMap { $0 }).min()
        if let first = firstStart, first.timeIntervalSince(range.start) > step, !gaps.contains(where: { $0.x0 <= 0.0001 }) {
            gaps.insert(AxisGap(x0: 0, x1: TimelineMath.fraction(first, in: range), reason: .notRunning), at: 0)
        }
        let axis = markers.map { m in
            AxisMarker(time: m.time, x: TimelineMath.fraction(m.time, in: range), kind: m.kind,
                       label: m.detail.isEmpty ? (m.owner?.name ?? "\(m.kind)") : m.detail)
        }
        return TimelineData(range: range, step: step, lanes: [cpu, mem, energy, network, temp], gaps: gaps, markers: axis,
                            events: markers.reversed(), owners: owners.points.isEmpty ? nil : owners)
    }

    /// Totals for a dragged stretch, from stored integer sums.
    static func summary(_ history: any HistoryQuerying, _ stretch: TimeRange) async throws -> StretchSummary {
        let r = stretch.interval
        let cpu = try await history.totals(.cpuTotal, in: r)
        let owners = try await history.ownerTotals(.cpuTime, in: r, limit: 1)
        let energy = try await history.totals(.systemEnergy, in: r)
        let netIn = try await history.totals(.networkIn, in: r)
        let netOut = try await history.totals(.networkOut, in: r)
        let memory = try await history.totals(.memoryUsed, in: r)
        let temperature = try await history.totals(.cpuTemperature, in: r)
        var s = StretchSummary(range: stretch)
        if let avg = cpu.average { s.cpuAverage = Fact("average", avg, .cores, range: stretch, estimated: cpu.estimated) }
        if let peak = cpu.peak { s.cpuPeak = Fact("peak", peak, .cores, at: cpu.peakAt) }
        if let core = cpu.coreSeconds, cpu.sampleCount > 0 { s.coreTime = Fact("core-time", core, .seconds, range: stretch) }
        if let top = owners.owners.first, let owner = top.owner, owners.total > 0 { s.leadingOwner = (owner.name, top.share) }
        if let wh = energy.wattHours, energy.sampleCount > 0 { s.energy = Fact("energy", wh, .wattHours, range: stretch, estimated: energy.estimated) }
        if netIn.sampleCount + netOut.sampleCount > 0 {
            s.traffic = Fact("traffic", Double(netIn.sum) + Double(netOut.sum), .transferBytes, range: stretch)
        }
        if let peak = memory.peak { s.memoryPeak = Fact("memory peak", peak, .bytes, at: memory.peakAt) }
        if let hot = temperature.peak { s.hottest = Fact("hottest", hot, .celsius, at: temperature.peakAt) }
        return s
    }
}

/// Who was using the Mac at one step, from the CPU stack (no query on hover).
struct PlayheadRow: Equatable, Sendable, Identifiable {
    var name: String
    var cores: Double
    var share: Double
    var id: String { name }
}

/// The timeline's state. Reads only while the area is open and only the visible range.
@MainActor @Observable
final class TimelineViewModel {
    var range: TimelineRange = .hour { didSet { if range != oldValue { reload() } } }
    private(set) var phase: AreaPhase = .loading
    private(set) var data: TimelineData?
    private(set) var loadedAt: Date?
    /// The playhead: follows the pointer unless pinned.
    var playhead: Date?
    private(set) var pinned = false
    /// The dragged stretch and its summary.
    private(set) var selection: TimeRange?
    private(set) var summary: StretchSummary?
    var showCompare = true

    @ObservationIgnored private let source: @MainActor () -> (any HistoryQuerying)?
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var active = false

    init(source: @escaping @MainActor () -> (any HistoryQuerying)?, now: @escaping @Sendable () -> Date = { Date() }) {
        self.source = source
        self.now = now
    }

    func activate() {
        guard !active else { return }
        active = true
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.load()
                try? await Task.sleep(for: self.range.refresh, tolerance: self.range.refresh / 4)
            }
        }
    }

    func deactivate() {
        active = false
        loop?.cancel()
        loop = nil
        if let loadedAt, phase == .ready { phase = .stale(since: loadedAt) }
    }

    private func reload() {
        data = nil
        phase = .loading
        clearSelection()
        guard active else { return }
        loop?.cancel()
        active = false
        activate()
    }

    @ObservationIgnored private var pendingFocus: TimeRange?

    /// Shows a stretch asked for elsewhere: the smallest range that holds it, the stretch selected.
    func focus(_ stretch: TimeRange) {
        let back = now().timeIntervalSince(stretch.start)
        let fit = TimelineRange.allCases.first { $0.length >= back } ?? .quarter
        pendingFocus = stretch
        if fit != range { range = fit } else if data != nil { applyFocus() }
    }

    private func applyFocus() {
        guard let stretch = pendingFocus, let data else { return }
        pendingFocus = nil
        let a = TimelineMath.fraction(stretch.start, in: data.range), b = TimelineMath.fraction(stretch.end, in: data.range)
        select(from: a, to: max(b, a + data.step / data.range.duration))
        pin(at: a)
    }

    /// One read of the visible range.
    func load() async {
        guard let history = source() else {
            phase = .unavailable(String(localized: "Recorded history could not be opened"))
            return
        }
        if data == nil { phase = .loading }
        do {
            let loaded = try await TimelineLoader.load(history, range: range, end: now())
            data = loaded
            loadedAt = now()
            // A playhead the range no longer holds (a shorter range was chosen, or the range moved
            // on) would be drawn clamped to an edge, at a moment it is not: it goes back to now.
            if let playhead, playhead < loaded.range.start || playhead > loaded.range.end { releasePlayhead() }
            phase = loaded.isEmpty ? .empty(String(localized: "No history recorded in the last \(range.rawValue)")) : .ready
            applyFocus()
        } catch {
            phase = .unavailable((error as? LocalizedError)?.errorDescription ?? String(describing: error))
        }
    }

    // MARK: Playhead

    func hover(at fraction: Double?) {
        guard !pinned else { return }
        playhead = fraction.flatMap(time(at:))
    }

    func pin(at fraction: Double) {
        playhead = time(at: fraction)
        pinned = playhead != nil
    }

    func releasePlayhead() {
        pinned = false
        playhead = nil
    }

    /// Left and right arrows: one step, pinning the playhead.
    func step(_ direction: Int) {
        guard let data else { return }
        let base = playhead ?? data.range.end.addingTimeInterval(-data.step / 2)
        let next = base.addingTimeInterval(Double(direction) * data.step)
        playhead = min(max(next, data.range.start), data.range.end.addingTimeInterval(-1))
        pinned = true
    }

    func time(at fraction: Double) -> Date? {
        guard let data else { return nil }
        let f = min(1, max(0, fraction))
        return data.range.start.addingTimeInterval(f * data.range.duration)
    }

    func x(of time: Date) -> Double? { data.map { TimelineMath.fraction(time, in: $0.range) } }

    /// Who was using the Mac at the playhead: the CPU layers of that step, busiest first.
    var playheadRows: [PlayheadRow] {
        guard let playhead, let owners = data?.owners else { return [] }
        guard let point = owners.points.first(where: { $0.start <= playhead && playhead < $0.start.addingTimeInterval($0.width) }),
              point.total > 0 else { return [] }
        var rows = owners.owners.enumerated().compactMap { i, o -> PlayheadRow? in
            guard i < point.values.count, point.values[i] > 0 else { return nil }
            return PlayheadRow(name: o.name, cores: point.values[i], share: point.values[i] / point.total)
        }
        if point.other > 0 { rows.append(PlayheadRow(name: String(localized: "Other"), cores: point.other, share: point.other / point.total)) }
        return rows.sorted { $0.cores != $1.cores ? $0.cores > $1.cores : $0.name < $1.name }
    }

    /// The lane's value at the playhead, or nil in a gap (shown as a dash, never 0).
    func value(of lane: Lane) -> Double? {
        guard let playhead else { return nil }
        return TimelineMath.point(at: playhead, in: lane.points)?.value
    }

    // MARK: Selection

    func select(from a: Double, to b: Double) {
        guard let start = time(at: min(a, b)), let end = time(at: max(a, b)), end.timeIntervalSince(start) >= (data?.step ?? 1) else {
            clearSelection(); return
        }
        selection = TimeRange(start: start, end: end)
        summary = nil
        Task { [weak self] in await self?.summarize() }
    }

    /// Sums the selected stretch; awaitable.
    func summarize() async {
        guard let stretch = selection, let history = source() else { return }
        let s = try? await TimelineLoader.summary(history, stretch)
        guard selection == stretch else { return }
        summary = s
    }

    func clearSelection() {
        selection = nil
        summary = nil
    }
}
