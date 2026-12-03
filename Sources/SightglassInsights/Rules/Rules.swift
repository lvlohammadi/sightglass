import Foundation
import SightglassEngine
import SightglassHistory

/// What one rule produced.
struct RuleResult: Sendable {
    var findings: [Finding] = []
    var notes: [RuleNote] = []
}

/// The fixed rules. Each is a function of history and the evaluation time, reads only the
/// ranges it needs, and states nothing its data does not support.
enum Rules {
    static func run(_ rule: FindingRule, _ c: RuleContext) async throws -> RuleResult {
        switch rule {
        case .sustainedCPU: try await sustainedCPU(c)
        case .memoryPressure: try await memoryPressure(c)
        case .swapGrowth: try await swapGrowth(c)
        case .leakSuspect: try await leakSuspect(c)
        case .thermalThrottling: try await thermalThrottling(c)
        case .batteryDrain: try await batteryDrain(c)
        case .diskFilling: try await diskFilling(c)
        case .networkDominance: try await networkDominance(c)
        case .idleCost: try await idleCost(c)
        case .connectivityDrops: try await connectivityDrops(c)
        case .poorInternet: try await poorInternet(c)
        }
    }

    static let minute: TimeInterval = 60

    /// A note for a series that has no samples in the range.
    static func missing(_ rule: FindingRule, _ key: SeriesKey) -> RuleNote {
        RuleNote(rule: rule, text: "\(key.rawValue) has no recorded samples in the range, so this rule cannot judge.")
    }

    // MARK: Sustained CPU

    /// One owner above `cpuShareOfCore` of a core in every minute for at least `cpuDuration`.
    static func sustainedCPU(_ c: RuleContext) async throws -> RuleResult {
        let t = c.thresholds
        let stacked = try await c.history.stackedOwners(.cpuTime, in: c.lookback, step: minute, top: 8)
        var out = RuleResult()
        if stacked.points.isEmpty { out.notes.append(RuleNote(rule: .sustainedCPU, text: "No per-owner CPU recorded in the range.")) }
        for (index, owner) in stacked.owners.enumerated() {
            let runs = Runs.find(c.layer(stacked, index: index), gaps: stacked.gaps) { $0.level > t.cpuShareOfCore }
            for run in runs where run.duration >= t.cpuDuration {
                let range = run.range
                let busy = try await c.history.totals(.cpuTotal, in: range.interval)
                var facts = [Fact("average", run.average, .shareOfCore, range: range, estimated: run.estimated),
                             Fact("for", run.duration, .seconds, range: range)]
                if let peak = run.peakStep {
                    facts.append(Fact("busiest minute", peak.level, .shareOfCore, range: peak.range, estimated: peak.estimated))
                }
                if let total = busy.coreSeconds, total > 0 {
                    facts.append(Fact("share of all busy CPU", min(1, run.average * run.duration / total), .fraction,
                                      range: range, estimated: true))
                }
                // A run that starts with the first recorded step may have begun before recording.
                let atLeast = run.start <= (stacked.points.first?.start ?? run.start) ? "at least " : ""
                let summary = "\(owner.name) used \(facts[0].text) on average for \(atLeast)\(Format.duration(seconds: run.duration)) "
                    + "(\(c.span(range)))."
                out.findings.append(Finding(
                    rule: .sustainedCPU, severity: .warning, entity: .owner(owner), summary: summary, facts: facts,
                    episode: range, evidence: Evidence(range: range, series: [SeriesDescriptor.cpuTotal.key], measures: [.cpuTime]),
                    ongoing: c.isOngoing(run.end, step: minute)))
            }
        }
        return out
    }

    // MARK: Memory pressure

    /// Minutes where pressure reached `pressureLevel`; names the launches and the largest owner
    /// growth in the `pressureLead` before the onset. "Before" is stated, never "because".
    static func memoryPressure(_ c: RuleContext) async throws -> RuleResult {
        let t = c.thresholds
        let series = try await c.history.series(.memoryPressure, in: c.lookback, step: minute)
        var out = RuleResult()
        guard !series.points.isEmpty else {
            out.notes.append(missing(.memoryPressure, SeriesDescriptor.memoryPressure.key)); return out
        }
        let steps = c.steps(series.points)
        // Pressure that lets up for less than half the lead is one episode.
        let runs = Runs.merge(Runs.find(steps, gaps: series.gaps) { $0.peak >= t.pressureLevel },
                              within: t.pressureLead / 2, gaps: series.gaps)
        for run in runs {
            let range = run.range
            let peak = run.steps.map(\.peak).max() ?? t.pressureLevel
            // The onset is known only when the step just before was recorded, contiguous and calm;
            // otherwise pressure may have begun earlier and no tie is claimed.
            let onsetKnown = steps.firstIndex(of: run.steps[0]).map { index in
                index > 0 && Runs.contiguous(steps[index - 1], run.steps[0], gaps: series.gaps)
                    && steps[index - 1].peak < t.pressureLevel && steps[index - 1].covered > 0
            } ?? false
            let level = peak >= 2 ? "critical" : "warning"
            var facts = [Fact("highest level", peak, .level, range: range),
                         Fact(onsetKnown ? "onset" : "since at least", run.start.timeIntervalSince1970, .date, at: run.start),
                         Fact("for", run.duration, .seconds, range: range)]
            let used = try await c.history.totals(.memoryUsed, in: DateInterval(start: run.start, duration: minute))
            if let bytes = used.average { facts.append(Fact("memory used at onset", bytes, .bytes, at: run.start)) }
            var tie: String
            if onsetKnown {
                let lead = DateInterval(start: run.start.addingTimeInterval(-t.pressureLead), end: run.start)
                let memory = try await c.history.stackedOwners(.memory, in: lead, step: minute, top: 10)
                // A launch is named only when the owner held at least `pressureGrowthBytes` at the onset.
                var heldAtOnset: [OwnerID: Double] = [:]
                for (index, owner) in memory.owners.enumerated() {
                    if let last = c.layer(memory, index: index).last { heldAtOnset[owner.id] = last.level }
                }
                let launches = try await c.history.markers(in: lead, kinds: [.launch]).filter { marker in
                    guard let id = marker.owner?.id else { return false }
                    return (heldAtOnset[id] ?? 0) >= t.pressureGrowthBytes
                }
                var growth: (owner: Owner, from: Step, to: Step)?
                for (index, owner) in memory.owners.enumerated() {
                    let layer = c.layer(memory, index: index)
                    guard let first = layer.first, let last = layer.last, last.start > first.start else { continue }
                    let grew = last.level - first.level
                    if grew >= t.pressureGrowthBytes, grew > (growth.map { $0.to.level - $0.from.level } ?? 0) {
                        growth = (owner, first, last)
                    }
                }
                var parts: [String] = []
                for marker in launches.prefix(3) {
                    guard let owner = marker.owner else { continue }
                    facts.append(Fact("\(owner.name) launched", marker.time.timeIntervalSince1970, .date, at: marker.time))
                    parts.append("\(owner.name) launched at \(c.clock(marker.time))")
                }
                if let g = growth {
                    let grew = TimeRange(start: g.from.start, end: g.to.end)
                    facts.append(Fact("\(g.owner.name) grew by", g.to.level - g.from.level, .bytes, range: grew))
                    facts.append(Fact("\(g.owner.name) memory at onset", g.to.level, .bytes, at: g.to.start))
                    parts.append("\(g.owner.name) grew by \(FactFormat.text(g.to.level - g.from.level, .bytes)) "
                                 + "to \(FactFormat.text(g.to.level, .bytes))")
                }
                let lead10 = Format.duration(seconds: t.pressureLead)
                tie = parts.isEmpty
                    ? " No launch or owner growth of \(FactFormat.text(t.pressureGrowthBytes, .bytes)) or more in the \(lead10) before."
                    : " In the \(lead10) before, " + parts.joined(separator: "; ") + "."
            } else {
                tie = " It may have begun before recording, so what came before is not known."
            }
            let within = run.range.duration > run.duration + 1 ? " within \(c.span(range))" : ""
            let summary = (onsetKnown
                ? "Memory pressure reached \(level) at \(c.clock(run.start)), for \(Format.duration(seconds: run.duration))\(within)."
                : "Memory pressure was at \(level) from at least \(c.clock(run.start)), for \(Format.duration(seconds: run.duration))\(within).") + tie
            out.findings.append(Finding(
                rule: .memoryPressure, severity: peak >= 2 ? .critical : .warning,
                entity: .series(SeriesDescriptor.memoryPressure.key), summary: summary, facts: facts, episode: range,
                evidence: Evidence(range: TimeRange(start: run.start.addingTimeInterval(-t.pressureLead), end: run.end),
                                   series: [SeriesDescriptor.memoryPressure.key, SeriesDescriptor.memoryUsed.key], measures: [.memory]),
                ongoing: c.isOngoing(run.end, step: minute)))
        }
        return out
    }

    // MARK: Swap growth

    /// The largest rise of swap in use from a low minute to a later high minute in the range.
    static func swapGrowth(_ c: RuleContext) async throws -> RuleResult {
        let series = try await c.history.series(.swapUsed, in: c.lookback, step: minute)
        var out = RuleResult()
        let steps = c.steps(series.points)
        guard !steps.isEmpty else { out.notes.append(missing(.swapGrowth, SeriesDescriptor.swapUsed.key)); return out }
        var lowest = 0
        var best: (low: Int, high: Int)?
        for i in steps.indices {
            if steps[i].level < steps[lowest].level { lowest = i }
            let grew = steps[i].level - steps[lowest].level
            if grew > (best.map { steps[$0.high].level - steps[$0.low].level } ?? 0) { best = (lowest, i) }
        }
        guard let b = best else { return out }
        let low = steps[b.low], high = steps[b.high]
        let grew = high.level - low.level
        guard grew >= c.thresholds.swapGrowthBytes else { return out }
        let range = TimeRange(start: low.start, end: high.end)
        let hours = max(range.duration, minute) / 3_600
        let facts = [Fact("from", low.level, .bytes, range: low.range), Fact("to", high.level, .bytes, range: high.range),
                     Fact("grew by", grew, .bytes, range: range), Fact("rate", grew / hours, .bytesPerHour, range: range)]
        let summary = "Swap grew by \(facts[2].text), from \(facts[0].text) to \(facts[1].text), "
            + "in \(Format.duration(seconds: range.duration)) (\(c.span(range)))."
        out.findings.append(Finding(
            rule: .swapGrowth, severity: .warning, entity: .series(SeriesDescriptor.swapUsed.key), summary: summary,
            facts: facts, episode: range,
            evidence: Evidence(range: range, series: [SeriesDescriptor.swapUsed.key, SeriesDescriptor.memoryPressure.key],
                               measures: [.memory]),
            ongoing: still(steps, high: high.level, grew: grew, c)))
        return out
    }

    /// Swap is still up: the latest step is within a tenth of the growth of the high, and recent.
    static func still(_ steps: [Step], high: Double, grew: Double, _ c: RuleContext) -> Bool {
        guard let latest = steps.last else { return false }
        return latest.level >= high - grew / 10 && c.isOngoing(latest.end, step: minute)
    }

    // MARK: Leak suspect

    /// An owner's footprint rising steadily: a line fits well, most steps rise, and the total
    /// growth is large. A leak is an inference, so the finding is an estimate.
    static func leakSuspect(_ c: RuleContext) async throws -> RuleResult {
        let t = c.thresholds
        let range = DateInterval(start: c.now.addingTimeInterval(-t.leakWindow), end: c.now)
        let stacked = try await c.history.stackedOwners(.memory, in: range, step: t.leakStep, top: 10)
        var out = RuleResult()
        if stacked.points.isEmpty { out.notes.append(RuleNote(rule: .leakSuspect, text: "No per-owner memory recorded in the range.")) }
        // macOS's own services are many processes that start and stop; their sum growing is not a leak.
        for (index, owner) in stacked.owners.enumerated() where owner.id.kind != .system && owner.id.kind != .other {
            for piece in Runs.pieces(c.layer(stacked, index: index), gaps: stacked.gaps)
            where piece.count >= t.leakMinimumPoints {
                guard let first = piece.first, let last = piece.last else { continue }
                let origin = first.start
                let points = piece.map { (x: $0.start.timeIntervalSince(origin) + $0.width / 2, y: $0.level) }
                guard let fit = LineFit(points) else { continue }
                let grew = last.level - first.level
                let rising = Double(zip(piece, piece.dropFirst()).filter { $1.level >= $0.level }.count) / Double(piece.count - 1)
                guard grew >= t.leakGrowthBytes, fit.slope > 0, fit.r2 >= t.leakMinimumFit, rising >= t.leakMinimumRising else { continue }
                let span = TimeRange(start: first.start, end: last.end)
                let facts = [Fact("from", first.level, .bytes, range: first.range), Fact("to", last.level, .bytes, range: last.range),
                             Fact("grew by", grew, .bytes, range: span),
                             Fact("trend", fit.slope * 3_600, .bytesPerHour, range: span, estimated: true),
                             Fact("fit (R²)", fit.r2, .fraction, range: span),
                             Fact("steps that did not shrink", rising, .fraction, range: span)]
                let summary = "\(owner.name) grew steadily from \(facts[0].text) to \(facts[1].text) over "
                    + "\(Format.duration(seconds: span.duration)) (\(facts[3].text)), which suggests a leak."
                out.findings.append(Finding(
                    rule: .leakSuspect, severity: .warning, entity: .owner(owner), summary: summary, facts: facts,
                    episode: span, evidence: Evidence(range: span, series: [SeriesDescriptor.memoryUsed.key], measures: [.memory]),
                    ongoing: c.isOngoing(last.end, step: t.leakStep), isEstimate: true))
            }
        }
        return out
    }

    // MARK: Thermal throttling

    /// Minutes where thermal pressure reached `throttleLevel`, with the top energy users then.
    static func thermalThrottling(_ c: RuleContext) async throws -> RuleResult {
        let t = c.thresholds
        let series = try await c.history.series(.thermalPressure, in: c.lookback, step: minute)
        var out = RuleResult()
        guard !series.points.isEmpty else {
            out.notes.append(missing(.thermalThrottling, SeriesDescriptor.thermalPressure.key)); return out
        }
        let runs = Runs.find(c.steps(series.points), gaps: series.gaps, holds: { $0.peak >= t.throttleLevel })
        for run in Runs.merge(runs, within: 300, gaps: series.gaps) {
            let range = run.range
            let peak = run.steps.map(\.peak).max() ?? t.throttleLevel
            var facts = [Fact("highest thermal level", peak, .level, range: range), Fact("for", run.duration, .seconds, range: range)]
            let temperature = try await c.history.totals(.cpuTemperature, in: range.interval)
            if let hottest = temperature.peak { facts.append(Fact("hottest CPU", hottest, .celsius, at: temperature.peakAt)) }
            let energy = try await c.history.ownerTotals(.energy, in: range.interval, limit: 3)
            var names: [String] = []
            for row in energy.owners {
                guard let owner = row.owner, row.sum > 0 else { continue }
                facts.append(Fact("\(owner.name) average power", row.average, .watts, range: range, estimated: true))
                names.append("\(owner.name) \(FactFormat.text(row.average, .watts))")
            }
            let state = peak >= 3 ? "critical" : "serious"
            let summary = "The Mac was throttling (thermal state \(state)) for \(Format.duration(seconds: run.duration)) "
                + "(within \(c.span(range)))" + (names.isEmpty ? "; no per-owner energy was recorded then." : "; top energy users: "
                    + names.joined(separator: ", ") + ".")
            out.findings.append(Finding(
                rule: .thermalThrottling, severity: peak >= 3 ? .critical : .warning, entity: .machine, summary: summary,
                facts: facts, episode: range,
                evidence: Evidence(range: range, series: [SeriesDescriptor.thermalPressure.key, SeriesDescriptor.cpuTemperature.key],
                                   measures: [.energy]),
                ongoing: c.isOngoing(run.end, step: minute)))
        }
        return out
    }

    // MARK: Battery drain

    /// A stretch where charge did not rise and fell by `drainFraction` over `drainDuration`,
    /// with owners ranked by energy over the same stretch.
    static func batteryDrain(_ c: RuleContext) async throws -> RuleResult {
        let t = c.thresholds
        let series = try await c.history.series(.batteryCharge, in: c.lookback, step: minute)
        var out = RuleResult()
        let steps = c.steps(series.points)
        guard !steps.isEmpty else { out.notes.append(missing(.batteryDrain, SeriesDescriptor.batteryCharge.key)); return out }
        // Episodes: contiguous steps where the charge never rose by more than half a point.
        var episodes: [[Step]] = []
        var current: [Step] = []
        for step in steps {
            if let last = current.last, Runs.contiguous(last, step, gaps: series.gaps), step.level <= last.level + 0.005 {
                current.append(step)
            } else {
                if current.count > 1 { episodes.append(current) }
                current = [step]
            }
        }
        if current.count > 1 { episodes.append(current) }
        for whole in episodes {
            // The stretch starts with the last step before the charge first falls: a flat lead-in
            // (on power at full charge, say) is not time spent draining.
            var flat = 0
            while flat + 1 < whole.count, whole[flat + 1].level >= whole[flat].level - 1e-9 { flat += 1 }
            let episode = Array(whole[flat...])
            guard let first = episode.first, let last = episode.last else { continue }
            let drop = first.level - last.level
            let range = TimeRange(start: first.start, end: last.end)
            let length = episode.reduce(0) { $0 + $1.width }
            guard drop >= t.drainFraction, length >= t.drainDuration else { continue }
            let rate = -drop / (length / 3_600)
            var facts = [Fact("from", first.level, .fraction, range: first.range), Fact("to", last.level, .fraction, range: last.range),
                         Fact("for", length, .seconds, range: range), Fact("rate", rate, .fractionPerHour, range: range)]
            let system = try await c.history.totals(.systemEnergy, in: range.interval)
            let owners = try await c.history.ownerTotals(.energy, in: range.interval, limit: 3)
            let systemSum = system.sampleCount > 0 ? Double(system.sum) : 0
            if let watts = system.average, system.sampleCount > 0 {
                facts.append(Fact("system power", watts, .watts, range: range, estimated: system.estimated))
            }
            var lead = ""
            for (rank, row) in owners.owners.enumerated() {
                guard let owner = row.owner, row.sum > 0 else { continue }
                facts.append(Fact("\(owner.name) energy", Double(row.sum) / 3.6e12, .wattHours, range: range))
                if systemSum > 0 {
                    facts.append(Fact("\(owner.name) share of system power", Double(row.sum) / systemSum, .fraction, range: range,
                                      estimated: true))
                }
                if rank == 0 {
                    let share = systemSum > 0 ? " (\(FactFormat.text(Double(row.sum) / systemSum, .fraction)) of system power)" : ""
                    lead = " \(owner.name) used the most energy, \(FactFormat.text(row.average, .watts))\(share)."
                }
            }
            if lead.isEmpty { lead = " No per-owner energy was recorded then." }
            let summary = "Battery fell from \(facts[0].text) to \(facts[1].text) in \(Format.duration(seconds: length)) "
                + "(\(facts[3].text))." + lead
            out.findings.append(Finding(
                rule: .batteryDrain, severity: rate <= -0.2 ? .warning : .info, entity: .machine, summary: summary, facts: facts,
                episode: range,
                evidence: Evidence(range: range, series: [SeriesDescriptor.batteryCharge.key, SeriesDescriptor.systemEnergy.key],
                                   measures: [.energy]),
                ongoing: last.end == steps.last?.end && c.isOngoing(last.end, step: minute)))
        }
        return out
    }

    // MARK: Disk filling

    /// Free space falling along a well-fitting line; the projected date it reaches zero is a
    /// forecast and marked as one. Silent when the projection is beyond `diskHorizon`.
    static func diskFilling(_ c: RuleContext) async throws -> RuleResult {
        let t = c.thresholds
        let range = DateInterval(start: c.now.addingTimeInterval(-t.diskWindow), end: c.now)
        let series = try await c.history.series(InsightSeries.diskAvailable, in: range, step: t.diskStep)
        var out = RuleResult()
        let steps = c.steps(series.points)
        guard steps.count >= 2, let first = steps.first, let last = steps.last else {
            out.notes.append(missing(.diskFilling, InsightSeries.diskAvailable.key)); return out
        }
        let origin = first.start
        guard steps.count >= 4, let fit = LineFit(steps.map { (x: $0.start.timeIntervalSince(origin) + $0.width / 2, y: $0.level) }) else {
            out.notes.append(RuleNote(rule: .diskFilling, text: "Fewer than 4 points of free space in the range; no trend is judged."))
            return out
        }
        let recorded = last.end.timeIntervalSince(first.start)
        guard recorded >= t.diskMinimumHistory else {
            out.notes.append(RuleNote(rule: .diskFilling, text: "Only \(Format.duration(seconds: recorded)) of free-space history; "
                                      + "\(Format.duration(seconds: t.diskMinimumHistory)) are needed before a date is projected."))
            return out
        }
        let loss = first.level - last.level
        guard fit.slope < 0, loss >= t.diskLossBytes, fit.r2 >= t.diskMinimumFit else { return out }
        let secondsLeft = last.level / -fit.slope
        guard secondsLeft <= t.diskHorizon else { return out }
        let span = TimeRange(start: first.start, end: last.end)
        let fullAt = last.end.addingTimeInterval(secondsLeft)
        let facts = [Fact("free now, with what can be purged", last.level, .diskBytes, range: last.range),
                     Fact("lost", loss, .diskBytes, range: span),
                     Fact("trend", fit.slope * 86_400, .diskBytesPerDay, range: span, estimated: true),
                     Fact("projected full", fullAt.timeIntervalSince1970, .date, at: fullAt, estimated: true),
                     Fact("time left", secondsLeft, .seconds, estimated: true),
                     Fact("fit (R²)", fit.r2, .fraction, range: span)]
        let severity: Severity = secondsLeft <= 86_400 ? .critical : (secondsLeft <= 7 * 86_400 ? .warning : .info)
        let summary = "The startup disk lost \(facts[1].text) in \(Format.duration(seconds: span.duration)) and has "
            + "\(facts[0].text) free; at this rate it is full in \(facts[4].text)."
        out.findings.append(Finding(
            rule: .diskFilling, severity: severity, entity: .volume("/"), summary: summary, facts: facts, episode: span,
            evidence: Evidence(range: span, series: [InsightSeries.diskAvailable.key, SeriesDescriptor.diskWrite.key],
                               measures: [.diskWrite]),
            ongoing: c.isOngoing(last.end, step: t.diskStep), isEstimate: true))
        return out
    }

    // MARK: Network dominance

    /// One owner above `networkShare` of all per-owner traffic over the range.
    static func networkDominance(_ c: RuleContext) async throws -> RuleResult {
        let t = c.thresholds
        let received = try await c.history.ownerTotals(.networkIn, in: c.lookback, limit: 5)
        let sent = try await c.history.ownerTotals(.networkOut, in: c.lookback, limit: 5)
        var out = RuleResult()
        let total = Double(received.total) + Double(sent.total)
        guard received.summed != nil || sent.summed != nil, total > 0 else {
            out.notes.append(RuleNote(rule: .networkDominance,
                                      text: "No per-owner network traffic is recorded (this macOS does not report it without elevated access)."))
            return out
        }
        guard total >= t.networkBytes else { return out }
        var byOwner: [OwnerID: (owner: Owner, bytes: Double)] = [:]
        for row in received.owners + sent.owners {
            guard let owner = row.owner else { continue }
            byOwner[owner.id, default: (owner, 0)].bytes += Double(row.sum)
        }
        guard let top = byOwner.values.sorted(by: { $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.owner.name < $1.owner.name }).first
        else { return out }
        let share = top.bytes / total
        guard share >= t.networkShare else { return out }
        let start = [received.summed?.start, sent.summed?.start].compactMap { $0 }.min() ?? c.lookback.start
        let end = [received.summed?.end, sent.summed?.end].compactMap { $0 }.max() ?? c.now
        let range = TimeRange(start: start, end: end)
        let facts = [Fact("\(top.owner.name) traffic", top.bytes, .transferBytes, range: range),
                     Fact("share of per-owner traffic", share, .fraction, range: range),
                     Fact("all per-owner traffic", total, .transferBytes, range: range)]
        let summary = "\(top.owner.name) moved \(facts[0].text), \(facts[1].text) of the traffic owners used "
            + "in the last \(Format.duration(seconds: range.duration))."
        out.findings.append(Finding(
            rule: .networkDominance, severity: .info, entity: .owner(top.owner), summary: summary, facts: facts, episode: range,
            evidence: Evidence(range: range, series: [SeriesDescriptor.networkIn.key, SeriesDescriptor.networkOut.key],
                               measures: [.networkIn, .networkOut]),
            ongoing: c.isOngoing(end, step: minute)))
        return out
    }

    // MARK: Idle cost

    /// A container runtime or model server holding memory in every step of the idle window
    /// while using almost no CPU; and disk held by worktrees or models with no activity.
    static func idleCost(_ c: RuleContext) async throws -> RuleResult {
        let t = c.thresholds
        let window = DateInterval(start: c.now.addingTimeInterval(-t.idleDuration), end: c.now)
        let range = TimeRange(start: window.start, end: window.end)
        let cpu = try await c.history.ownerTotals(.cpuTime, in: window, limit: 50)
        var out = RuleResult()
        guard cpu.coveredSeconds >= t.idleMinimumCoverage * t.idleDuration else {
            out.notes.append(RuleNote(rule: .idleCost, text: "Only \(Format.duration(seconds: cpu.coveredSeconds)) of the last "
                                      + "\(Format.duration(seconds: t.idleDuration)) were recorded, too little to say anything did nothing."))
            return out
        }
        let covered = cpu.coveredSeconds
        // An owner not listed by name had no CPU above zero in any interval where it was kept,
        // or sat in "other" there; either way it used at most what "other" used in all.
        let unlistedBound = cpu.other?.average ?? 0
        func cpuShare(_ id: OwnerID) -> (share: Double, bound: Bool) {
            if let row = cpu.owners.first(where: { $0.owner?.id == id }) { return (row.average, false) }
            return (unlistedBound, true)
        }
        let memory = try await c.history.stackedOwners(.memory, in: window, step: 300, top: 20)
        for (index, owner) in memory.owners.enumerated() where owner.id.kind == .containerRuntime || owner.id.kind == .modelServer {
            let layer = c.layer(memory, index: index)
            guard layer.count == memory.points.count, !layer.isEmpty,
                  let held = layer.map(\.level).min(), held >= t.idleMemoryBytes,
                  case let (share, bound) = cpuShare(owner.id), share <= t.idleCPUShare else { continue }
            let average = layer.reduce(0) { $0 + $1.level * $1.width } / layer.reduce(0) { $0 + $1.width }
            let facts = [Fact("memory held", average, .bytes, range: range), Fact("least memory held", held, .bytes, range: range),
                         Fact(bound ? "CPU at most" : "CPU", share, .shareOfCore, range: range),
                         Fact("idle for at least", covered, .seconds, range: range)]
            let kind = owner.id.kind == .containerRuntime ? "container runtime" : "model server"
            let summary = "\(owner.name) (\(kind)) holds \(facts[0].text) and used \(bound ? "at most " : "")\(facts[2].text) "
                + "for the last \(Format.duration(seconds: t.idleDuration))."
            out.findings.append(Finding(
                rule: .idleCost, severity: .info, entity: .owner(owner), summary: summary, facts: facts, episode: range,
                evidence: Evidence(range: range, measures: [.memory, .cpuTime]), ongoing: true))
        }
        for holding in c.diskHoldings.sorted(by: { $0.entity.key < $1.entity.key }) where holding.bytes >= t.idleDiskBytes {
            if let last = holding.lastActivity, last > window.start { continue }
            var facts = [Fact("disk held", holding.bytes, .diskBytes, at: holding.measuredAt)]
            if let path = holding.worktreePath {
                let receipt = try await c.history.receipt(.worktree(path), in: window)
                if receipt.cpuTime.available {
                    let share = Double(receipt.cpuTime.sum) / 1e9 / covered
                    // The most it could have used, counting CPU that may sit in "other".
                    let bound = share + Double(receipt.cpuTime.possiblyInOther) / 1e9 / covered
                    guard bound <= t.idleCPUShare else { continue }
                    facts.append(Fact("CPU of processes there", share, .shareOfCore, range: range))
                    if let peak = receipt.peakMemoryBytes, peak > 0 {
                        facts.append(Fact("memory of processes there", peak, .bytes, at: receipt.peakMemoryAt))
                    }
                } else if holding.lastActivity == nil {
                    // No CPU was recorded per worktree in the window: what ran there is unknown,
                    // not zero, and nothing else says the folder is idle.
                    continue
                }
            } else if holding.lastActivity == nil {
                continue
            }
            if let last = holding.lastActivity { facts.append(Fact("last activity", last.timeIntervalSince1970, .date, at: last)) }
            facts.append(Fact("idle for at least", t.idleDuration, .seconds, range: range))
            let summary = "\(holding.entity.name) holds \(facts[0].text) of disk with no activity "
                + "for the last \(Format.duration(seconds: t.idleDuration))."
            out.findings.append(Finding(
                rule: .idleCost, severity: .info, entity: holding.entity, summary: summary, facts: facts, episode: range,
                evidence: Evidence(range: range, measures: [.cpuTime]), ongoing: true))
        }
        return out
    }

    // MARK: Connectivity drops

    /// Stretches of at least `dropDuration` with no network connection.
    static func connectivityDrops(_ c: RuleContext) async throws -> RuleResult {
        let t = c.thresholds
        let series = try await c.history.series(InsightSeries.networkConnected, in: c.lookback, step: 10)
        var out = RuleResult()
        guard !series.points.isEmpty else {
            out.notes.append(missing(.connectivityDrops, InsightSeries.networkConnected.key)); return out
        }
        let drops = Runs.find(c.steps(series.points), gaps: series.gaps) { $0.low < 0.5 }
            .filter { $0.duration >= t.dropDuration }
        guard let first = drops.first, let last = drops.last else { return out }
        let range = TimeRange(start: first.start, end: last.end)
        let down = drops.reduce(0) { $0 + $1.duration }
        let longest = drops.max { $0.duration < $1.duration } ?? first
        let facts = [Fact("drops", Double(drops.count), .count, range: range), Fact("time without a connection", down, .seconds, range: range),
                     Fact("longest", longest.duration, .seconds, range: longest.range)]
        let times = drops.count == 1 ? "once" : "\(drops.count) times"
        let summary = "The network connection dropped \(times) since \(c.clock(first.start)), "
            + "for \(facts[1].text) in all; the longest lasted \(facts[2].text) (\(c.span(longest.range)))."
        out.findings.append(Finding(
            rule: .connectivityDrops, severity: drops.count >= 3 ? .warning : .info, entity: .machine, summary: summary,
            facts: facts, episode: range, evidence: Evidence(range: range, series: [InsightSeries.networkConnected.key]),
            ongoing: c.isOngoing(last.end, step: 10)))
        return out
    }

    /// Poor internet quality: loss or round trip to the user's public target above the
    /// thresholds for at least `poorDuration`, from the probe rounds the recorder stores.
    static func poorInternet(_ c: RuleContext) async throws -> RuleResult {
        let t = c.thresholds
        let step: TimeInterval = 60
        let loss = try await c.history.series(.internetLoss, in: c.lookback, step: step)
        let latency = try await c.history.series(.internetLatency, in: c.lookback, step: step)
        var out = RuleResult()
        guard !loss.points.isEmpty else {
            out.notes.append(missing(.poorInternet, SeriesDescriptor.internetLoss.key)); return out
        }
        let latencyAt = Dictionary(latency.points.map { ($0.start, $0.average) }, uniquingKeysWith: { a, _ in a })
        let lossSteps = c.steps(loss.points)
        let poor = Runs.find(lossSteps, gaps: loss.gaps) { step in
            step.level >= t.poorLoss || (latencyAt[step.start] ?? 0) >= t.poorLatencyMilliseconds
        }.filter { $0.duration >= t.poorDuration }
        guard let worst = poor.max(by: { $0.duration < $1.duration }), let last = poor.last else { return out }
        let worstLatency = latency.points.filter { $0.start >= worst.start && $0.start < worst.end }.map(\.average).max()
        var facts = [Fact("loss", worst.average, .fraction, range: worst.range),
                     Fact("poor for", worst.duration, .seconds, range: worst.range)]
        if let worstLatency { facts.append(Fact("highest round trip", worstLatency, .milliseconds, range: worst.range)) }
        let summary = "The internet was poor for \(facts[1].text) (\(c.span(worst.range))): \(facts[0].text) of probes lost"
            + (worstLatency != nil ? ", round trips up to \(facts[2].text)." : ".")
        out.findings.append(Finding(
            rule: .poorInternet, severity: worst.average >= 0.2 ? .warning : .info, entity: .machine, summary: summary,
            facts: facts, episode: worst.range,
            evidence: Evidence(range: worst.range, series: [SeriesDescriptor.internetLoss.key, SeriesDescriptor.internetLatency.key]),
            ongoing: c.isOngoing(last.end, step: step)))
        return out
    }
}
