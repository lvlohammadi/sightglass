import Foundation
import SightglassDeveloper
import SightglassEngine
import SightglassHistory

/// Receipt figures from the stored integer sums of recorded history.
struct HistoryReceiptSource: ReceiptSource {
    let reader: any HistoryQuerying

    func figures(for scope: ReceiptUnit.Scope, in span: DateInterval) async throws -> ReceiptFigures {
        let subject: ReceiptSubject
        switch scope {
        case .worktree(let path, _): subject = .worktree(path)
        case .owners(let ids, _): subject = .owners(Set(ids))
        }
        return Self.figures(try await reader.receipt(subject, in: span), span: span)
    }

    static func figures(_ r: SightglassHistory.Receipt, span: DateInterval) -> ReceiptFigures {
        func reading(_ figure: ReceiptFigure, _ what: String) -> Reading<Int64> {
            guard figure.available else { return .unavailable(String(localized: "\(what) is not recorded for this")) }
            // What may sit in "other" makes the figure a lower bound: an estimate.
            return figure.possiblyInOther > 0 ? .estimated(figure.sum) : .measured(figure.sum)
        }
        let cpu = reading(r.cpuTime, String(localized: "CPU time")).map { Double($0) / 1e9 }
        let energy = reading(r.energy, String(localized: "Energy")).map { Double($0) / 3.6e12 }
        let written = reading(r.diskWrite, String(localized: "Disk writing")).map { UInt64(max(0, $0)) }
        let transferred = reading(r.networkIn, String(localized: "Network use")).combined(with: reading(r.networkOut, String(localized: "Network use"))) {
            UInt64(max(0, $0 + $1))
        }
        let peak: Reading<UInt64> = r.peakMemoryBytes.map {
            let bytes = UInt64(max(0, $0.rounded()))
            return r.peakMemoryExact ? .measured(bytes) : .estimated(bytes)
        } ?? .unavailable(String(localized: "Memory is not recorded for this"))
        return ReceiptFigures(duration: span.duration, coveredSeconds: r.coveredSeconds, coreSeconds: cpu, peakMemoryBytes: peak,
                              energyWattHours: energy, transferredBytes: transferred, writtenBytes: written)
    }
}

extension ReceiptUnit {
    /// A finished work unit from the developer module, charged to its worktree over its span.
    /// Returns nil for a unit still running or with no worktree to charge it to.
    init?(_ unit: WorkUnit, previous: WorkUnit? = nil) {
        guard let end = unit.endedAt, let worktree = unit.worktree, end > unit.startedAt else { return nil }
        let kind: Kind = switch unit.kind {
        case .build: .build
        case .test: .test
        case .install: .install
        case .pull: .pull
        case .agentSession: .agentSession
        case .simulator: .simulator
        }
        let previousSpan = previous.flatMap { p in p.endedAt.map { DateInterval(start: p.startedAt, end: max($0, p.startedAt)) } }
        self.init(id: unit.id, kind: kind, title: unit.label, span: DateInterval(start: unit.startedAt, end: end),
                  previousSpan: previousSpan,
                  scope: .worktree(path: worktree, title: URL(fileURLWithPath: worktree).lastPathComponent), scopeIsWider: true)
    }

    /// A whole calendar day in one worktree, compared with the day before.
    static func worktreeDay(path: String, title: String, day: Date, calendar: Calendar = .current) -> ReceiptUnit {
        let start = calendar.startOfDay(for: day)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
        let previousStart = calendar.date(byAdding: .day, value: -1, to: start) ?? start.addingTimeInterval(-86_400)
        return ReceiptUnit(id: "day:\(path):\(Int(start.timeIntervalSince1970))", kind: .worktreeDay, title: title,
                           span: DateInterval(start: start, end: min(end, max(start, Date()))),
                           previousSpan: DateInterval(start: previousStart, end: start),
                           scope: .worktree(path: path, title: title), scopeIsWider: false)
    }
}

extension ReceiptModel {
    /// A receipt over the app's recorded history.
    static func recorded(_ unit: ReceiptUnit, model: AppModel) -> ReceiptModel {
        model.historyStore.open()
        guard let reader = model.historyStore.reader else {
            return ReceiptModel(unit: unit, source: UnavailableReceiptSource(reason: String(localized: "No recorded history yet")))
        }
        return ReceiptModel(unit: unit, source: HistoryReceiptSource(reader: reader))
    }
}

struct UnavailableReceiptSource: ReceiptSource {
    let reason: String
    func figures(for scope: ReceiptUnit.Scope, in span: DateInterval) async throws -> ReceiptFigures {
        throw StoreError.unavailable(reason)
    }
}
