import Foundation
import Observation
import SightglassEngine

/// What a receipt is for: a finished piece of work or a day in a worktree.
struct ReceiptUnit: Sendable, Equatable, Identifiable {
    enum Kind: String, Sendable, CaseIterable {
        case build, test, install, pull, agentSession, simulator, worktreeDay

        var symbol: String {
            switch self {
            case .build: "hammer"
            case .test: "checkmark.diamond"
            case .install: "shippingbox"
            case .pull: "arrow.down.circle"
            case .agentSession: "sparkles"
            case .simulator: "iphone"
            case .worktreeDay: "calendar"
            }
        }

        var label: String {
            switch self {
            case .build: String(localized: "Build")
            case .test: String(localized: "Tests")
            case .install: String(localized: "Install")
            case .pull: String(localized: "Pull")
            case .agentSession: String(localized: "Agent session")
            case .simulator: String(localized: "Simulator")
            case .worktreeDay: String(localized: "Day")
            }
        }
    }

    /// Whose recorded use the figures are.
    enum Scope: Sendable, Equatable {
        /// A worktree by path (nil: not in a worktree), with its display title.
        case worktree(path: String?, title: String)
        /// A set of owners by identity.
        case owners([OwnerID], title: String)

        var title: String {
            switch self {
            case .worktree(_, let title), .owners(_, let title): title
            }
        }
    }

    var id: String
    var kind: Kind
    var title: String
    var span: DateInterval
    /// The previous similar run, if one is known; otherwise the span of the same length before.
    var previousSpan: DateInterval?
    var scope: Scope
    /// True when the scope holds more than this unit (a build's worktree also holds everything
    /// else that ran there), so the figures are an upper estimate and carry ≈.
    var scopeIsWider: Bool
}

/// A receipt's figures. Every one comes from stored integer sums.
struct ReceiptFigures: Sendable, Equatable {
    var duration: TimeInterval
    /// Seconds the recorder covered in the span.
    var coveredSeconds: Double
    var coreSeconds: Reading<Double>
    var peakMemoryBytes: Reading<UInt64>
    var energyWattHours: Reading<Double>
    /// Bytes received plus bytes sent.
    var transferredBytes: Reading<UInt64>
    var writtenBytes: Reading<UInt64>
}

protocol ReceiptSource: Sendable {
    func figures(for scope: ReceiptUnit.Scope, in span: DateInterval) async throws -> ReceiptFigures
}

/// Loads a receipt and the previous comparable one.
@MainActor @Observable
final class ReceiptModel {
    enum Phase: Equatable {
        case idle, loading, ready
        /// Nothing was recorded during the unit.
        case noHistory
        case unavailable(String)
    }

    let unit: ReceiptUnit
    private(set) var phase: Phase = .idle
    private(set) var current: ReceiptFigures?
    private(set) var previous: ReceiptFigures?
    @ObservationIgnored private let source: any ReceiptSource

    init(unit: ReceiptUnit, source: any ReceiptSource) {
        self.unit = unit
        self.source = source
    }

    var previousSpan: DateInterval {
        unit.previousSpan ?? DateInterval(start: unit.span.start.addingTimeInterval(-unit.span.duration), duration: unit.span.duration)
    }

    func load() async {
        guard phase != .loading else { return }
        phase = .loading
        do {
            let now = try await source.figures(for: unit.scope, in: unit.span)
            current = now
            let before = try await source.figures(for: unit.scope, in: previousSpan)
            previous = before.coveredSeconds > 0 ? before : nil
            phase = now.coveredSeconds > 0 ? .ready : .noHistory
        } catch {
            phase = .unavailable((error as? LocalizedError)?.errorDescription ?? String(describing: error))
        }
    }

    /// Shows fixed figures without reading anything; for previews and renders.
    func showPreview(current: ReceiptFigures, previous: ReceiptFigures?) {
        self.current = current
        self.previous = previous
        phase = .ready
    }

    /// Change from the previous run as a fraction (0.12 is 12% more); nil when either side is unknown.
    static func change(_ now: Reading<Double>, _ before: Reading<Double>?) -> Double? {
        guard let a = now.value, let b = before?.value, b > 0 else { return nil }
        return a / b - 1
    }

    func shownFigures(_ figures: ReceiptFigures?) -> [(label: String, shown: Shown)] {
        guard let f = figures else {
            return Self.labels.map { ($0, Shown.dash(String(localized: "Not recorded"))) }
        }
        let wider = unit.scopeIsWider
        func mark<T>(_ r: Reading<T>) -> Reading<T> {
            guard wider, case .measured(let v) = r else { return r }
            return .estimated(v)
        }
        return [
            (String(localized: "Duration"), Shown(text: Self.duration(f.duration))),
            (String(localized: "Core time"), Shown.from(mark(f.coreSeconds)) { Self.duration($0) }),
            (String(localized: "Peak memory"), .bytes(mark(f.peakMemoryBytes))),
            // One decimal always, so two energies side by side read alike ("2.0 Wh" beside "2.3 Wh").
            (String(localized: "Energy"), Shown.from(mark(f.energyWattHours), unit: "Wh") { Format.fixed($0, decimals: 1) }),
            (String(localized: "Transferred"), Self.transferred(mark(f.transferredBytes), recording: HistorySettings.shared.recordNetworkInBackground)),
            (String(localized: "Written"), Self.decimal(mark(f.writtenBytes))),
        ]
    }

    /// "4 m 12 s" under an hour (a receipt keeps the seconds), otherwise the app's duration format.
    static func duration(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "—" }
        let total = Int(seconds.rounded())
        guard total < 3_600 else { return Format.duration(seconds: seconds) }
        return total >= 60 ? "\(total / 60) m \(total % 60) s" : "\(total) s"
    }

    /// Network bytes need the background network recording; without it a missing figure says how to get it.
    static func transferred(_ reading: Reading<UInt64>, recording: Bool) -> Shown {
        if !recording, case .unavailable = reading {
            return .dash(String(localized: "Turn on Record network usage in the background (Settings › History)"))
        }
        return decimal(reading)
    }

    /// Amounts of data moved, in decimal units like Finder and network tools.
    static func decimal(_ reading: Reading<UInt64>) -> Shown {
        switch reading {
        case .measured(let v): let q = Format.diskBytes(v); return Shown(text: q.value, unit: q.unit, state: .measured)
        case .estimated(let v): let q = Format.diskBytes(v); return Shown(text: q.value, unit: q.unit, state: .estimated)
        case .unavailable(let reason): return .dash(reason)
        }
    }

    static let labels = [String(localized: "Duration"), String(localized: "Core time"), String(localized: "Peak memory"),
                         String(localized: "Energy"), String(localized: "Transferred"), String(localized: "Written")]
}
