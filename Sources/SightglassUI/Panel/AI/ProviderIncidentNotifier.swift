import Foundation
import SightglassAI

/// Posts one notification per provider incident, through the same path as alert rules
/// (`AlertNotifier.systemPost`: the system asks for permission once, and posts nothing if refused).
/// Incidents already posted are remembered across launches, so none is posted twice.
@MainActor
final class ProviderIncidentNotifier {
    private let post: AlertNotifier.Post
    private let defaults: UserDefaults
    static let postedKey = "ai.providerIncidents.posted.v1"
    private var posted: Set<String>

    init(defaults: UserDefaults = .standard, post: AlertNotifier.Post? = nil) {
        self.defaults = defaults
        self.post = post ?? AlertNotifier.systemPost
        posted = Set(defaults.stringArray(forKey: Self.postedKey) ?? [])
    }

    /// Posts every incident not posted before. The first look after switching on only records what is
    /// already open, so turning the feature on does not post a backlog.
    func consider(_ statuses: [ProviderStatus], firstLook: Bool) {
        var changed = false
        for status in statuses {
            for incident in status.incidents {
                let key = "\(status.provider.id)/\(incident.id)"
                guard posted.insert(key).inserted else { continue }
                changed = true
                if !firstLook {
                    post("\(status.provider.name): \(incident.name)", "\(incident.status.capitalized) · impact \(incident.impact)",
                         "provider-incident-\(key)")
                }
            }
        }
        if changed {
            // Keep the store small: the newest 500 keys are enough to never repeat a live incident.
            defaults.set(Array(posted.suffix(500)), forKey: Self.postedKey)
        }
    }
}
