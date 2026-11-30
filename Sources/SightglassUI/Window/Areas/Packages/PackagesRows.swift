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

    /// One hue per category, spread evenly around the wheel, so no two categories share a colour
    /// however many there are.
    static func color(_ index: Int, of count: Int) -> Color {
        Color(hue: hue(index, of: count), saturation: 0.58, brightness: 0.86)
    }

    static func hue(_ index: Int, of count: Int) -> Double {
        (0.58 + Double(index) / Double(max(count, 1))).truncatingRemainder(dividingBy: 1)
    }

    /// A command or path with the home folder written as `~`, as every other path in the area.
    static func tilde(_ text: String, home: String = DeveloperRows.displayHome) -> String {
        text.replacingOccurrences(of: home + "/", with: "~/")
    }

    static let notMeasured = "Not measured"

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
        Shown.from(used.date) { Format.duration(seconds: max(0, now.timeIntervalSince($0))) + " ago" }
    }

    /// One line per suggestion, with the size.
    static func suggestions(_ u: PackagesUpdate, unusedDays: Double?, oldToolchains: Bool, now: Date = Date()) -> [String] {
        var out: [String] = []
        if let days = unusedDays {
            for f in u.folders {
                guard let d = f.lastUsed.date.value, now.timeIntervalSince(d) > days * 86_400, f.rebuildSource?.canRebuild == true else { continue }
                out.append("\(DeveloperRows.shortPath(f.path)) · \(own(f.size).inline) · unused \(Format.duration(seconds: now.timeIntervalSince(d)))")
            }
        }
        if oldToolchains {
            for t in u.toolchains where !t.isDefault {
                guard let d = t.lastUsed.date.value, now.timeIntervalSince(d) > 90 * 86_400 else { continue }
                out.append("\(t.runtime) \(t.version.version) · \(size(t.size).inline) · \(t.uninstallCommand?.displayString ?? "no uninstall command")")
            }
        }
        return out
    }
}
