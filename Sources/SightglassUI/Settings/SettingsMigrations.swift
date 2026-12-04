import Foundation
import SightglassEngine

/// Ordered, one-time changes to the stored settings, run at launch before anything reads them.
///
/// A release that renames a key, changes a stored type or splits a setting adds a step here that
/// rewrites the old form into the new one, and the readers keep reading only the new form. Each
/// step runs once per preferences file: the number of the last step run is stored under
/// `versionKey`. A step must keep the user's choice; where the old value cannot be converted it
/// is left in place under its old key for a later step. A step must also be safe on settings
/// already in the new form: an import or a synced folder from an older copy brings back an older
/// number (`SettingsTransfer`), and the steps after it run again on the next launch.
///
/// An older copy of the app opened after a newer one (a downgrade) runs nothing and never lowers
/// the stored number, so the newer copy does not run its steps twice when it comes back.
enum SettingsMigrations {
    struct Step: Sendable {
        let version: Int
        let summary: String
        let run: @Sendable (UserDefaults) -> Void
    }

    static let versionKey = "settings.schemaVersion"
    /// The app version that last opened this preferences file.
    static let lastAppVersionKey = "settings.lastAppVersion"

    static let steps: [Step] = [
        // The settings as 1.0.3 stores them. Nothing to rewrite: from here on each change of a
        // stored form is a step after this one.
        Step(version: 1, summary: "Baseline: the stored forms of 1.0.3") { _ in },
    ]

    static var latest: Int { steps.map(\.version).max() ?? 0 }

    /// Runs every step this preferences file has not had, in order. Returns the versions run.
    @discardableResult
    static func run(_ defaults: UserDefaults = .standard, steps: [Step] = steps, appVersion: String = SightglassVersion.current) -> [Int] {
        let stored = defaults.integer(forKey: versionKey)
        var ran: [Int] = []
        for step in steps.sorted(by: { $0.version < $1.version }) where step.version > stored {
            step.run(defaults)
            // Stored after each step, so a step that stops the app is not run again with its
            // predecessors on the next launch.
            defaults.set(step.version, forKey: versionKey)
            ran.append(step.version)
        }
        defaults.set(appVersion, forKey: lastAppVersionKey)
        return ran
    }
}
