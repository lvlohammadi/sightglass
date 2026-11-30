import Foundation
import SwiftUI
import Testing
@testable import SightglassUI

@MainActor @Suite struct VisualReviewTests {
    @Test func oneQualifierOnBatteryMinutes() {
        #expect(BatteryImpact.marked(minutes: 0.3) == "<1 min")
        #expect(BatteryImpact.marked(minutes: 38) == "≈ 38 min")
        #expect(BatteryImpact.marked(minutes: 72.4) == "≈ 1 h 12 min")
    }

    @Test func lensLineBreaksOnlyAtUnrecordedBuckets() {
        let rect = CGRect(x: 0, y: 0, width: 100, height: 40)
        func pieces(_ path: Path) -> Int {
            var count = 0
            path.forEach { if case .move = $0 { count += 1 } }
            return count
        }
        // The app had no value in buckets 3 and 7, but something was recorded: one line.
        var values: [Double?] = (0..<10).map { 0.1 + Double($0) / 100 }
        values[3] = nil; values[7] = nil
        #expect(pieces(HourLine(values: values, recorded: Array(repeating: true, count: 10)).path(in: rect)) == 1)
        // Nothing at all was recorded in buckets 4–5 (asleep): two pieces.
        var recorded = Array(repeating: true, count: 10)
        recorded[4] = false; recorded[5] = false
        #expect(pieces(HourLine(values: values, recorded: recorded).path(in: rect)) == 2)
        // Without the recorded flags, a nil still breaks the line (older callers).
        #expect(pieces(HourLine(values: values).path(in: rect)) == 3)
    }

    @Test func appsTableNeverSqueezesTheNameColumn() {
        // The narrowest table fits the main window's narrowest content column (980 − sidebar − padding).
        let narrowestContent: CGFloat = 980 - Tokens.Space.sidebarWidth - 1 - 4 * Tokens.Space.windowPad
        #expect(OwnerTable.minimumWidth <= narrowestContent)
        #expect(OwnerTable.nameMinimum >= 150)
    }
}
