import Foundation
import SightglassEngine

/// The sentence a graph shows when part of it is coarser than one second, so a reduced
/// read rate is never shown as if it were a measurement every second.
enum ResolutionNote {
    static func text(_ history: VitalsHistory, feed: Feed, points: Int, mode: PerformanceMode,
                     now: Date = Date(), calendar: Calendar = .current) -> String? {
        guard let coarse = history.coarse(feed, lastPoints: points) else { return nil }
        let step = Int(coarse.step.rounded())
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeStyle = .short
        formatter.dateStyle = .none
        return "\(step)-second points before \(formatter.string(from: coarse.until)) (\(PerformanceModeInfo.title(mode)) mode)"
    }
}
