import Foundation
import SightglassEngine
import SightglassPackages
import SwiftUI

/// Formatting and derivations for the Packages area. Pure, for the view-model tests.
enum PackagesRows {
    struct Part: Equatable { var name: String; var bytes: UInt64 }

    /// Bytes per language, largest first, from the module's own summaries.
    static func languageParts(_ summaries: [EcosystemSummary]) -> [Part] {
        summaries.map { Part(name: $0.ecosystem.displayName, bytes: $0.cacheBytes + $0.dependencyBytes + $0.toolchainBytes) }
            .filter { $0.bytes > 0 }.sorted { $0.bytes > $1.bytes }
    }

    /// One colour per category: eight hues chosen to stay apart (blue, purple, pink, orange,
    /// yellow, teal, red, grey); beyond eight, hues spread evenly around the wheel.
    static func color(_ index: Int, of count: Int) -> Color {
        if count <= palette.count { return Color(hue: palette[index].hue, saturation: palette[index].saturation, brightness: palette[index].brightness) }
        return Color(hue: hue(index, of: count), saturation: 0.58, brightness: 0.86)
    }

    static let palette: [(hue: Double, saturation: Double, brightness: Double)] = [
        (0.58, 0.60, 0.88), (0.76, 0.55, 0.88), (0.93, 0.55, 0.90), (0.08, 0.65, 0.92),
        (0.15, 0.70, 0.92), (0.47, 0.60, 0.78), (0.00, 0.62, 0.86), (0.60, 0.08, 0.70),
    ]

    static func hue(_ index: Int, of count: Int) -> Double {
        if count <= palette.count { return palette[index].hue }
        return (0.58 + Double(index) / Double(max(count, 1))).truncatingRemainder(dividingBy: 1)
    }

    /// A command or path with the home folder written as `~`, as every other path in the area.
    static func tilde(_ text: String, home: String = DeveloperRows.displayHome) -> String {
        text.replacingOccurrences(of: home + "/", with: "~/")
    }

    static let notMeasured = String(localized: "Not measured")

    static func size(_ report: SizeReport?) -> Shown {
        guard let r = report else { return .dash(notMeasured) }
        let q = Format.diskBytes(r.allocatedBytes)
        return Shown(text: q.value, unit: q.unit, state: r.complete && r.unreadableCount == 0 ? .measured : .estimated)
    }

    /// What removing the folder alone frees.
    static func own(_ report: SizeReport?) -> Shown {
        guard let r = report else { return .dash(notMeasured) }
        return Shown.from(r.exclusiveBytes) { Format.diskBytes($0).text }
    }

    /// Bytes shared by hard link with a store outside: not freed by removing the folder.
    static func linked(_ report: SizeReport?) -> Shown {
        guard let r = report else { return .dash(notMeasured) }
        return r.hardLinkedOutsideBytes == 0 ? Shown(text: "") : Shown(text: Format.diskBytes(r.hardLinkedOutsideBytes).text)
    }

    static func lastUsed(_ used: LastUsed, now: Date = Date()) -> Shown {
        Shown.from(used.date) { ago(now.timeIntervalSince($0)) }
    }

    /// "now" under a minute, otherwise "3 h ago", "142 d ago": a zero second part is dropped.
    static func ago(_ seconds: Double) -> String {
        guard seconds.isFinite else { return "—" }
        if seconds < 60 { return String(localized: "now") }
        return String(localized: "\(span(seconds)) ago")
    }

    /// A duration with a zero second part dropped: "96 d", "4 h 48 m".
    static func span(_ seconds: Double) -> String {
        Format.duration(seconds: seconds).replacingOccurrences(of: " 0 h", with: "").replacingOccurrences(of: " 0 m", with: "")
    }

    /// Whether any folder is hard-linked to files outside it, so the Linked column says something.
    static func anyLinked(_ folders: [DependencyFolder]) -> Bool {
        folders.contains { ($0.size?.hardLinkedOutsideBytes ?? 0) > 0 }
    }

    /// One line per suggestion, with the size.
    static func suggestions(_ u: PackagesUpdate, unusedDays: Double?, oldToolchains: Bool, now: Date = Date()) -> [String] {
        var out: [String] = []
        if let days = unusedDays {
            for f in u.folders {
                guard let d = f.lastUsed.date.value, now.timeIntervalSince(d) > days * 86_400, f.rebuildSource?.canRebuild == true else { continue }
                out.append("\(DeveloperRows.shortPath(f.path)) · \(own(f.size).inline) · " + String(localized: "unused \(span(now.timeIntervalSince(d)))"))
            }
        }
        if oldToolchains {
            for t in u.toolchains where !t.isDefault {
                guard let d = t.lastUsed.date.value, now.timeIntervalSince(d) > 90 * 86_400 else { continue }
                out.append("\(t.runtime) \(t.version.version) · \(size(t.size).inline) · \(t.uninstallCommand?.displayString ?? String(localized: "no uninstall command"))")
            }
        }
        return out
    }
}
