import Foundation

/// Where the two update checks keep the time of their last check. Sightglass's own release check
/// and the app-updates feature used to share `updates.lastCheck`, so either check could postpone
/// the other by up to a day. Each now has its own key.
enum UpdateCheckKeys {
    static let legacy = "updates.lastCheck"
    static let selfUpdate = "selfUpdate.lastCheck"
    static let appUpdates = "appUpdates.lastCheck"

    /// Moves a value under the shared key to both new keys (neither check runs earlier than it
    /// would have), then removes the shared key. Safe to call any number of times.
    static func migrate(_ defaults: UserDefaults) {
        guard let old = defaults.object(forKey: legacy) as? Date else { return }
        for key in [selfUpdate, appUpdates] where defaults.object(forKey: key) == nil { defaults.set(old, forKey: key) }
        defaults.removeObject(forKey: legacy)
    }
}
