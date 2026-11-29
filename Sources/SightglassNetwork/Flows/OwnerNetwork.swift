import Foundation
import SightglassEngine

/// Puts the network monitor's per-app rates on the engine's owners, so every owner row, table
/// and the Lens show network beside CPU, memory and energy.
///
/// The two sides share one key: an `AppRef` made from an owner is `kind:key`, the same owner
/// the engine's classifier produced. Received plus sent is the owner's rate. An owner with no
/// flows in an available sample used no network (0, measured). When no current sample exists
/// (the monitor reads only while a view shows network), the owner keeps an unavailable reading
/// that says why.
public enum OwnerNetwork {
    /// A sample older than this is not "now" for an owner row.
    public static let maxAge: TimeInterval = 5

    public static let notRead = OwnerUsage.noNetwork

    public static func merge(_ owners: [OwnerUsage], sample: NetworkSample?, now: Date = Date()) -> [OwnerUsage] {
        guard let sample, now.timeIntervalSince(sample.takenAt) <= maxAge else {
            return owners.map { var o = $0; o.networkBytesPerSecond = .unavailable(notRead); return o }
        }
        guard let apps = sample.apps.value else {
            let reason = sample.apps.reason ?? notRead
            return owners.map { var o = $0; o.networkBytesPerSecond = .unavailable(reason); return o }
        }
        var rates: [String: Double] = [:]
        for app in apps {
            guard let rate = app.rate else { continue }
            rates[app.app.key, default: 0] += rate.rxBytesPerSecond + rate.txBytesPerSecond
        }
        return owners.map { owner in
            var o = owner
            o.networkBytesPerSecond = .measured(rates[key(owner.owner)] ?? 0)
            return o
        }
    }

    /// The key an `AppRef` made from this owner carries.
    public static func key(_ owner: Owner) -> String { AppRef(owner).key }
}
