import Foundation
import SightglassEngine

/// Where stored rows come from. The SQLite reader and the in-memory store each provide one;
/// `QueryFront` answers every query from it, so both give the same answers.
protocol RowSource {
    var vitalsTiers: TierLadder { get }
    var ownerTiers: TierLadder { get }
    /// Rows of every tier that overlap `[from, to)` (`overlapping`) or start in it.
    func seriesRows(_ descriptor: SeriesDescriptor, from: Int64, to: Int64, overlapping: Bool) throws -> [SeriesRow]
    func usageRows(_ key: UsageKey, from: Int64, to: Int64, overlapping: Bool) throws -> [UsageRow]
    /// Rows of every tier whose bucket holds `t`.
    func usageRows(_ key: UsageKey, containing t: Int64) throws -> [UsageRow]
    /// The owner in a slot; nil for an unknown slot or a worktree slot.
    func owner(_ slot: Int64) throws -> Owner?
    /// The slot of an owner or worktree, if it was ever stored.
    func slot(for subject: SubjectID) throws -> Int64?
    /// Stored hour values for `[from, to)`, oldest first.
    func hourly(_ subject: HourlySubject, from: Int64, to: Int64) throws -> [HourValue]
    /// Hours up to this start (exclusive) have stored hour values; later hours are computed from rows.
    func hourlyDone() throws -> Int64?
    func gaps(from: Int64, to: Int64) throws -> [Gap]
    func markers(from: Int64, to: Int64, kinds: Set<MarkerKind>) throws -> [Marker]
    /// The owner or worktree in a slot, with its stored name.
    func subject(_ slot: Int64) throws -> SubjectInfo?
    /// True when any vitals bucket starts in `[from, to)`.
    func hasRows(from: Int64, to: Int64) throws -> Bool
}

enum QueryFront {
    static func bounds(_ range: DateInterval) -> (Int64, Int64) {
        (TimeMath.milliseconds(range.start), TimeMath.milliseconds(range.end))
    }

    static func series(_ source: some RowSource, _ descriptor: SeriesDescriptor, in range: DateInterval,
                       step: TimeInterval) throws -> SeriesResult {
        let (a, b) = bounds(range)
        let rows = try source.seriesRows(descriptor, from: a, to: b, overlapping: true)
        let points = QueryEngine.points(rows, descriptor: descriptor,
                                        step: QueryEngine.step(step, base: source.vitalsTiers.baseWidthMilliseconds))
        return SeriesResult(descriptor: descriptor, range: range, points: points, gaps: try source.gaps(from: a, to: b))
    }

    static func stacked(_ source: some RowSource, _ measure: OwnerMeasure, in range: DateInterval, step: TimeInterval,
                        top: Int) throws -> StackedOwners {
        let (a, b) = bounds(range)
        let rows = try source.usageRows(.owners(measure), from: a, to: b, overlapping: true)
        let result = QueryEngine.stacked(rows, measure: measure,
                                         step: QueryEngine.step(step, base: source.ownerTiers.baseWidthMilliseconds), top: top)
        var owners: [Owner] = []
        var keep: [Int] = []
        for (index, slot) in result.slots.enumerated() {
            if let owner = try source.owner(slot) { owners.append(owner); keep.append(index) }
        }
        var points = result.points
        if keep.count != result.slots.count {
            // An owner without a name row cannot be shown; its share moves to "other".
            points = points.map { point in
                var p = point
                p.values = keep.map { point.values[$0] }
                p.other = point.total - p.values.reduce(0, +)
                return p
            }
        }
        return StackedOwners(measure: measure, range: range, owners: owners, points: points, gaps: try source.gaps(from: a, to: b))
    }

    static func ranking(_ source: some RowSource, _ measure: OwnerMeasure, at time: Date, limit: Int) throws -> OwnerRanking? {
        let t = TimeMath.milliseconds(time)
        guard let ranked = QueryEngine.ranking(try source.usageRows(.owners(measure), containing: t), at: t) else { return nil }
        let total = ranked.total
        var owners: [RankedOwner] = []
        var named: Int64 = 0
        for entry in ranked.owners.prefix(max(0, limit)) {
            guard let owner = try source.owner(entry.slot) else { continue }
            named = named.saturatingAdd(entry.sum)
            owners.append(RankedOwner(owner: owner, value: QueryEngine.level(entry.sum, total: total, measure: measure),
                                      share: total.sum != 0 ? Double(entry.sum) / Double(total.sum) : 0))
        }
        return OwnerRanking(measure: measure, time: time,
                            bucket: DateInterval(start: TimeMath.date(ranked.start), duration: TimeInterval(ranked.width) / 1_000),
                            owners: owners, other: QueryEngine.level(total.sum - named, total: total, measure: measure),
                            total: QueryEngine.level(total.sum, total: total, measure: measure),
                            estimated: total.estimatedCount > 0)
    }

    static func totals(_ source: some RowSource, _ descriptor: SeriesDescriptor, in range: DateInterval) throws -> SeriesTotals {
        let (a, b) = bounds(range)
        return QueryEngine.totals(try source.seriesRows(descriptor, from: a, to: b, overlapping: false),
                                  descriptor: descriptor, range: range)
    }

    static func ownerTotals(_ source: some RowSource, _ measure: OwnerMeasure, in range: DateInterval,
                            limit: Int) throws -> OwnerTotals {
        let (a, b) = bounds(range)
        let rows = try source.usageRows(.owners(measure), from: a, to: b, overlapping: false)
        var names: [Int64: Owner] = [:]
        for slot in Set(rows.map(\.slot)) where slot > 0 {
            names[slot] = try source.owner(slot)
        }
        return QueryEngine.ownerTotals(rows, measure: measure, range: range, limit: limit, owner: { names[$0] })
    }
}

// MARK: Signature features

extension QueryFront {
    /// The usage series and slot of an owner or worktree subject; nil slot when never stored.
    static func usageSubject(_ source: some RowSource, _ subject: BaselineSubject) throws -> (UsageKey, Int64?)? {
        switch subject {
        case .owner(let id, let measure): (.owners(measure), try source.slot(for: SubjectID(id)))
        case .worktree(let path, let measure): (.worktrees(measure), try source.slot(for: .worktree(path)))
        case .series: nil
        }
    }

    /// Hour values in `[from, to)`: stored ones up to the last processed hour, computed from rows after it.
    static func hourValues(_ source: some RowSource, _ subject: BaselineSubject, from: Int64, to: Int64) throws -> [HourValue] {
        let done = min(try source.hourlyDone() ?? from, to)
        var values: [HourValue] = []
        let hourly: HourlySubject
        if let (key, slot) = try usageSubject(source, subject) {
            guard let slot else { return [] }
            hourly = .usage(key, slot)
            if done < to {
                let rows = try source.usageRows(key, from: max(from, done), to: to, overlapping: false)
                values += (Hourly.usage(rows)[slot] ?? [:]).values
            }
        } else if case .series(let descriptor) = subject {
            hourly = .series(descriptor.key)
            if done < to {
                let rows = try source.seriesRows(descriptor, from: max(from, done), to: to, overlapping: false)
                values += Hourly.series(rows).values
            }
        } else {
            return []
        }
        if from < done { values += try source.hourly(hourly, from: from, to: done) }
        return values.sorted { $0.hour < $1.hour }
    }

    static func baseline(_ source: some RowSource, _ subject: BaselineSubject, window: BaselineWindow, asOf: Date,
                         timeZone: TimeZone) throws -> Baseline {
        let to = TimeMath.alignDown(TimeMath.milliseconds(asOf), Hourly.width)
        let from = to - Int64(window.rawValue) * 86_400_000
        return Baselines.build(try hourValues(source, subject, from: from, to: to), subject: subject, window: window,
                               asOf: asOf, timeZone: timeZone)
    }

    static func sustained(_ source: some RowSource, _ subject: BaselineSubject, above threshold: Double, minutes: Double,
                          in range: DateInterval) throws -> SustainedRun? {
        let (_, b) = bounds(range)
        let a = TimeMath.milliseconds(range.start)
        let levels: [(t: Int64, width: Int64, level: Double?)]
        if let (key, slot) = try usageSubject(source, subject) {
            guard let slot else { return nil }
            levels = Baselines.levels(usage: try source.usageRows(key, from: .min / 2, to: b, overlapping: false),
                                      slot: slot, measure: key.measure)
        } else if case .series(let descriptor) = subject {
            levels = Baselines.levels(series: try source.seriesRows(descriptor, from: .min / 2, to: b, overlapping: false),
                                      descriptor: descriptor)
        } else {
            return nil
        }
        let minimum = Int64((max(0, minutes) * 60_000).rounded())
        let runs = Baselines.runs(levels, above: threshold, minimum: minimum)
        guard let latest = runs.last(where: { $0.end > a && $0.start < b }), let first = levels.first else { return nil }
        let earlier = runs.contains { $0.end <= latest.start }
        return SustainedRun(start: TimeMath.date(latest.start), end: TimeMath.date(latest.end), peak: latest.peak,
                            isFirst: !earlier, historyCheckedFrom: TimeMath.date(first.t),
                            coarsestWidthChecked: TimeInterval(levels.map(\.width).max() ?? 0) / 1_000)
    }

    static func receipt(_ source: some RowSource, _ subject: ReceiptSubject, in range: DateInterval) throws -> Receipt {
        let (a, b) = bounds(range)
        let slots: Set<Int64>
        let worktree: Bool
        switch subject {
        case .owners(let ids):
            slots = Set(try ids.compactMap { try source.slot(for: SubjectID($0)) })
            worktree = false
        case .worktree(let path):
            slots = Set([try source.slot(for: .worktree(path))].compactMap { $0 })
            worktree = true
        }
        let wanted = subjectCount(subject)
        var covered = 0.0
        var first = Int64.max, last = Int64.min
        var peak: (value: Double, at: Int64)?

        func figure(_ measure: OwnerMeasure) throws -> ReceiptFigure {
            let key = UsageKey(measure: measure, worktree: worktree)
            let rows = try source.usageRows(key, from: a, to: b, overlapping: false)
            var intervals: [Int64: ReceiptInterval] = [:]
            for row in rows {
                var i = intervals[row.t] ?? ReceiptInterval()
                if row.slot == OwnerSlot.total { i.total.merge(row.bucket) }
                else if row.slot == OwnerSlot.other { i.other = i.other.saturatingAdd(row.bucket.sum) }
                else if slots.contains(row.slot) { i.named[row.slot].merge(row.bucket) }
                intervals[row.t] = i
                first = min(first, row.t)
                last = max(last, row.t + row.width)
            }
            var sum: Int64 = 0, missing: Int64 = 0
            for (t, i) in intervals {
                for bucket in i.named.values { sum = sum.saturatingAdd(bucket.sum) }
                if i.named.count < wanted { missing = missing.saturatingAdd(i.other) }
                guard measure == .memory, let total = i.total else { continue }
                if wanted == 1, let mine = i.named.values.first {
                    // One subject: its stored per-sample peak.
                    if peak.map({ mine.maximum > $0.value || (mine.maximum == $0.value && mine.maximumAtMilliseconds < $0.at) }) ?? true {
                        peak = (mine.maximum, mine.maximumAtMilliseconds)
                    }
                } else if !i.named.isEmpty {
                    let level = QueryEngine.level(i.named.values.reduce(Int64(0)) { $0.saturatingAdd($1.sum) }, total: total, measure: measure)
                    // Intervals come out of a dictionary in no fixed order: a tie goes to the earlier
                    // one, as for a single subject, so the same history always gives the same time.
                    if peak.map({ level > $0.value || (level == $0.value && t < $0.at) }) ?? true { peak = (level, t) }
                }
            }
            // The largest coverage of any measure: with CPU time unrecorded (unavailable) and energy
            // or memory recorded, the span is not "nothing recorded".
            covered = max(covered, intervals.values.compactMap(\.total).reduce(0) { $0 + Double($1.durationNanoseconds) / 1e9 })
            return ReceiptFigure(measure: measure, sum: sum, possiblyInOther: missing, available: !intervals.isEmpty)
        }

        let cpu = try figure(.cpuTime)
        let receipt = Receipt(subject: subject, range: range, summed: nil, coveredSeconds: 0, cpuTime: cpu,
                              energy: try figure(.energy), diskRead: try figure(.diskRead), diskWrite: try figure(.diskWrite),
                              networkIn: try figure(.networkIn), networkOut: try figure(.networkOut),
                              peakMemoryBytes: nil, peakMemoryAt: nil, peakMemoryExact: wanted == 1)
        _ = try figure(.memory)
        var result = receipt
        result.coveredSeconds = covered
        result.peakMemoryBytes = peak?.value
        result.peakMemoryAt = peak.map { TimeMath.date($0.at) }
        result.summed = first <= last ? DateInterval(start: TimeMath.date(first), end: TimeMath.date(last)) : nil
        return result
    }

    struct ReceiptInterval {
        var total: UsageBucket?
        var other: Int64 = 0
        var named: [Int64: UsageBucket] = [:]
    }

    private static func subjectCount(_ subject: ReceiptSubject) -> Int {
        switch subject {
        case .owners(let ids): ids.count
        case .worktree: 1
        }
    }

    static func replay(_ source: some RowSource, series: [SeriesDescriptor], measures: [OwnerMeasure], in range: DateInterval,
                       step: TimeInterval, top: Int) throws -> [ReplayFrame] {
        let (a, b) = bounds(range)
        let stepMs = QueryEngine.step(step, base: source.vitalsTiers.baseWidthMilliseconds)
        var frames: [Int64: ReplayFrame] = [:]
        for descriptor in series {
            let rows = try source.seriesRows(descriptor, from: a, to: b, overlapping: false)
            for point in QueryEngine.points(rows, descriptor: descriptor, step: stepMs) {
                let t = TimeMath.milliseconds(point.start)
                var frame = frames[t] ?? ReplayFrame(start: point.start, width: point.width, values: [:], rankings: [:])
                frame.width = max(frame.width, point.width)
                frame.values[descriptor.key] = point
                frames[t] = frame
            }
        }
        var names: [Int64: Owner?] = [:]
        func name(_ slot: Int64) throws -> Owner? {
            if let known = names[slot] { return known }
            let owner = try source.owner(slot)
            names[slot] = owner
            return owner
        }
        for measure in measures {
            // Intervals by (width, start); each frame takes the finest one holding its start.
            let rows = try source.usageRows(.owners(measure), from: a, to: b, overlapping: true)
            var intervals: [Int64: [Int64: [UsageRow]]] = [:]
            for row in rows { intervals[row.width, default: [:]][row.t, default: []].append(row) }
            let widths = intervals.keys.sorted()
            var rankings: [Int64: [Int64: OwnerRanking]] = [:]
            for t in frames.keys {
                for width in widths {
                    let start = TimeMath.alignDown(t, width)
                    guard let interval = intervals[width]?[start] else { continue }
                    if let cached = rankings[width]?[start] {
                        frames[t]?.rankings[measure] = cached
                        break
                    }
                    guard let ranked = QueryEngine.ranking(interval, at: start) else { continue }
                    var owners: [RankedOwner] = []
                    var named: Int64 = 0
                    for entry in ranked.owners.prefix(max(0, top)) {
                        guard let owner = try name(entry.slot) else { continue }
                        named = named.saturatingAdd(entry.sum)
                        owners.append(RankedOwner(owner: owner, value: QueryEngine.level(entry.sum, total: ranked.total, measure: measure),
                                                  share: ranked.total.sum != 0 ? Double(entry.sum) / Double(ranked.total.sum) : 0))
                    }
                    let ranking = OwnerRanking(
                        measure: measure, time: TimeMath.date(start),
                        bucket: DateInterval(start: TimeMath.date(ranked.start), duration: TimeInterval(ranked.width) / 1_000),
                        owners: owners, other: QueryEngine.level(ranked.total.sum - named, total: ranked.total, measure: measure),
                        total: QueryEngine.level(ranked.total.sum, total: ranked.total, measure: measure),
                        estimated: ranked.total.estimatedCount > 0)
                    rankings[width, default: [:]][start] = ranking
                    frames[t]?.rankings[measure] = ranking
                    break
                }
            }
        }
        return frames.sorted { $0.key < $1.key }.map(\.value)
    }
}

extension QueryFront {
    static func stackedWorktrees(_ source: some RowSource, _ measure: OwnerMeasure, in range: DateInterval, step: TimeInterval,
                                 top: Int) throws -> StackedWorktrees {
        let (a, b) = bounds(range)
        let rows = try source.usageRows(.worktrees(measure), from: a, to: b, overlapping: true)
        let result = QueryEngine.stacked(rows, measure: measure,
                                         step: QueryEngine.step(step, base: source.ownerTiers.baseWidthMilliseconds), top: top)
        let slices = try result.slots.map { slot -> WorktreeSlice in
            let info = try source.subject(slot)
            let key = info?.key ?? ""
            return WorktreeSlice(path: key.isEmpty ? nil : key, title: info?.name ?? "Not in a worktree")
        }
        return StackedWorktrees(measure: measure, range: range, worktrees: slices, points: result.points,
                                gaps: try source.gaps(from: a, to: b))
    }
}
