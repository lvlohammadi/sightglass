import Foundation
import SightglassDeveloper
import SightglassEngine

/// One finished build, test run or install in the recent list: how it ended, how long it took,
/// and how that compares with the run of the same command before it. Derived from the finished
/// units the view model holds; nothing is stored.
struct WorkUnitRow: Identifiable, Equatable {
    /// How a unit ended, by its exit status.
    enum Outcome: Equatable {
        case succeeded
        case failed(status: Int32)
        /// The exit was not observed, so neither success nor failure is claimed.
        case unknown
    }

    var id: String
    var label: String
    /// The folder it ran in.
    var place: String
    var outcome: Outcome
    /// Start to end; an estimate when the end was only noticed in a sweep.
    var duration: Shown
    /// "12 s faster", "8 s slower", "same time"; nil when there is no earlier run of the same
    /// command in the list, or either duration is unavailable.
    var comparison: Shown? = nil
    /// What the comparison is with: "The run before it took 1 m 14 s".
    var comparisonHelp = ""

    /// The outcome in words; a dash when the exit was not observed.
    var outcomeText: String {
        switch outcome {
        case .succeeded: return String(localized: "succeeded")
        case .failed: return String(localized: "failed")
        case .unknown: return "—"
        }
    }

    /// The exit status behind the outcome, for the tooltip.
    var outcomeHelp: String {
        switch outcome {
        case .succeeded: return String(localized: "Succeeded: exit status 0")
        case .failed(let status): return String(localized: "Failed: exit status \(String(status))")
        case .unknown: return String(localized: "The exit status was not observed")
        }
    }

    /// The symbol that stands for the outcome; each outcome has its own shape, not only its own colour.
    var symbol: String {
        switch outcome {
        case .succeeded: return "checkmark.circle"
        case .failed: return "xmark.circle"
        case .unknown: return "questionmark.circle"
        }
    }

    // MARK: Deriving the rows

    /// A row per finished unit, newest first. `finished` may be in any order and may name a unit
    /// twice; a unit without an end is still running and has no row. `query` filters the rows
    /// shown, while every finished unit stays a candidate for "the run before".
    static func rows(_ finished: [WorkUnit], query: String = "") -> [WorkUnitRow] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        var seen = Set<String>()
        var ended: [(unit: WorkUnit, at: Date)] = []
        for unit in finished {
            guard let at = unit.endedAt, seen.insert(unit.id).inserted else { continue }
            ended.append((unit, at))
        }
        let newestFirst = ended.enumerated().sorted { a, b in
            a.element.at == b.element.at ? a.offset < b.offset : a.element.at > b.element.at
        }.map { $0.element.unit }
        return newestFirst.filter { unit in
            q.isEmpty || unit.label.lowercased().contains(q) || (unit.worktree?.lowercased().contains(q) ?? false)
        }.map { row($0, history: newestFirst) }
    }

    /// The row of one finished unit, compared with the run of the same command before it in `history`.
    static func row(_ unit: WorkUnit, history: [WorkUnit]) -> WorkUnitRow {
        let took = seconds(unit)
        var result = WorkUnitRow(id: unit.id, label: unit.label, place: DeveloperRows.folderName(unit.worktree ?? unit.workingDirectory),
                                 outcome: outcome(unit), duration: Shown.from(took) { span($0) })
        if let before = previous(of: unit, in: history) {
            let earlier = seconds(before)
            result.comparison = comparison(took, previous: earlier)
            if result.comparison != nil, let was = earlier.value {
                let length = span(was)
                result.comparisonHelp = String(localized: "The run before it took \(length)")
            }
        }
        return result
    }

    /// Succeeded with exit status 0, failed with any other; unknown when the exit was not observed.
    static func outcome(_ unit: WorkUnit) -> Outcome {
        guard let status = unit.exitStatus else { return .unknown }
        return status == 0 ? .succeeded : .failed(status: status)
    }

    /// Seconds from start to end: measured when the kernel reported the end, an estimate when
    /// the unit was only found gone in a sweep, unavailable while it runs.
    static func seconds(_ unit: WorkUnit) -> Reading<TimeInterval> {
        guard let ended = unit.endedAt else { return .unavailable(String(localized: "Still running")) }
        let length = ended.timeIntervalSince(unit.startedAt)
        guard length.isFinite, length >= 0 else { return .unavailable(String(localized: "Its end was recorded before its start")) }
        return unit.endExact ? .measured(length) : .estimated(length)
    }

    /// The most recent finished run of the same command (same kind, worktree and command shape)
    /// that ended before `unit` started. A run that only shares the tool is not "the same unit".
    static func previous(of unit: WorkUnit, in history: [WorkUnit]) -> WorkUnit? {
        guard let match = WorkUnitHistory.previous(similarTo: unit, in: history), match.similarity == .sameCommand else { return nil }
        return match.unit
    }

    /// "58 s", "1 m 14 s", "2 h 14 m": the seconds are kept under an hour, where a build's time is read.
    static func span(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "—" }
        let total = Int(min(seconds, 1e15).rounded())
        if total >= 3_600 { return "\(total / 3_600) h \(total % 3_600 / 60) m" }
        if total >= 60 { return "\(total / 60) m \(total % 60) s" }
        return "\(total) s"
    }

    /// How `seconds` compares with the run before: "12 s faster", "8 s slower", "same time" when
    /// they differ by less than a second. Nil when either duration is unavailable; an estimate
    /// when either one is.
    static func comparison(_ seconds: Reading<TimeInterval>, previous: Reading<TimeInterval>) -> Shown? {
        let difference = seconds.combined(with: previous) { $0 - $1 }
        guard let delta = difference.value, delta.isFinite else { return nil }
        let amount = span(abs(delta))
        let text: String
        if abs(delta).rounded() < 1 {
            text = String(localized: "same time")
        } else if delta < 0 {
            text = String(localized: "\(amount) faster")
        } else {
            text = String(localized: "\(amount) slower")
        }
        return difference.isEstimated ? Shown(text: text, state: .estimated) : Shown(text: text)
    }
}
