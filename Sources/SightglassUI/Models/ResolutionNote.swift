import Foundation
import SightglassEngine

/// The sentence a graph shows when part of it is coarser than one second, so a reduced
/// read rate is never shown as if it were a measurement every second.
@MainActor
enum ResolutionNote {
    /// Built once: a DateFormatter costs about 4 ms to make, and the window asks every second.
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.timeStyle = .short
        f.dateStyle = .none
        return f
    }()

    static func text(_ history: VitalsHistory, feed: Feed, points: Int, mode: PerformanceMode,
                     now: Date = Date(), calendar: Calendar = .current) -> String? {
        guard let coarse = history.coarse(feed, lastPoints: points) else { return nil }
        let step = Int(coarse.step.rounded())
        formatter.calendar = calendar
        return "\(step)-second points before \(formatter.string(from: coarse.until)) (\(PerformanceModeInfo.title(mode)) mode)"
    }
}
