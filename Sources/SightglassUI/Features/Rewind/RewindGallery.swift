import Foundation
import SightglassEngine
import SwiftUI

/// Fixed frames for previews and `--render`: a build spike at minute 20 of an hour.
enum RewindPreview {
    static let end = Date(timeIntervalSince1970: 1_800_003_600)
    static var range: DateInterval { DateInterval(start: end.addingTimeInterval(-3_600), end: end) }

    static func frames() -> [RewindFrame] {
        (0..<3_600).map { second in
            let busy = second >= 1_200 && second < 1_500
            return RewindFrame(
                time: range.start.addingTimeInterval(Double(second)), width: 1,
                cpu: .measured(busy ? 0.71 : 0.12), memoryUsedBytes: .measured(UInt64((busy ? 13.4 : 10.1) * 1_073_741_824)),
                powerWatts: .measured(busy ? 38.5 : 9.2), networkInBytesPerSecond: .measured(busy ? 2_400_000 : 41_000),
                owners: busy
                    ? [RewindOwner(id: "a", name: "swift-build", cores: 6.1), RewindOwner(id: "b", name: "Xcode", cores: 1.2),
                       RewindOwner(id: "c", name: "Safari", cores: 0.3)]
                    : [RewindOwner(id: "c", name: "Safari", cores: 0.4), RewindOwner(id: "d", name: "Mail", cores: 0.1)])
        }
    }

    @MainActor static func model(at second: Double) -> RewindModel {
        let model = RewindModel(source: StaticRewindSource(frames: frames()), playhead: RewindPlayhead())
        model.showPreview(frames(), range: range, at: range.start.addingTimeInterval(second))
        return model
    }
}

/// A source over fixed frames.
struct StaticRewindSource: RewindSource {
    let frames: [RewindFrame]
    func hasHistory(in range: DateInterval) async throws -> Bool { frames.contains { range.contains($0.time) } }
    func frames(in range: DateInterval) async throws -> [RewindFrame] {
        frames.filter { $0.time >= range.start && $0.time < range.end }
    }
}

final class RewindGallery: GalleryEntries {
    override class var entries: [GalleryEntry] {
        [
            GalleryEntry("feature-rewind") { _ in
                RewindControl(model: RewindPreview.model(at: 1_330)).frame(width: 420).padding(12)
            },
            GalleryEntry("feature-rewind-empty") { _ in
                let model = RewindModel(source: StaticRewindSource(frames: []), playhead: RewindPlayhead())
                model.showNoHistory(range: RewindPreview.range)
                return RewindControl(model: model).frame(width: 420).padding(12)
            },
        ]
    }
}
