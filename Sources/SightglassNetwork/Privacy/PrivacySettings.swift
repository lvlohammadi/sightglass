import Foundation
import SightglassEngine

/// What the network module keeps about sites. Site names never leave the Mac in any case.
public struct PrivacySettings: Sendable, Codable, Equatable {
    /// How long per-site detail is kept in history.
    public enum SiteHistory: Sendable, Codable, Equatable {
        /// Sites are shown live but never written to history.
        case off
        /// Site detail older than this many hours becomes "not recorded"; totals stay.
        case hours(Int)
        /// Kept as long as the history itself.
        case keep
    }

    public var siteHistory: SiteHistory
    /// App keys (`AppRef.key`) or app names whose traffic is not itemised. Their bytes are still
    /// counted, under one "Excluded apps" row with no sites, so the totals still add up.
    public var excludedApps: Set<String>

    /// Creates settings. Default: site detail for 30 days, nothing excluded.
    public init(siteHistory: SiteHistory = .hours(24 * 30), excludedApps: Set<String> = []) {
        self.siteHistory = siteHistory; self.excludedApps = excludedApps
    }

    /// The row excluded apps are counted under.
    public static let excludedApp = AppRef(key: "excluded", name: "Excluded apps", kind: .other)

    /// True when the app is excluded by key or by name.
    public func isExcluded(_ app: AppRef) -> Bool {
        excludedApps.contains(app.key) || excludedApps.contains(app.name)
    }

    /// The slice as it may be shown or stored: excluded apps folded, sites dropped for them.
    public func apply(to slice: TrafficSlice) -> TrafficSlice {
        guard isExcluded(slice.app) else { return slice }
        var s = slice
        s.app = Self.excludedApp
        s.site = .notRecorded
        return s
    }

    /// The slice as it may be written to history.
    public func forHistory(_ slice: TrafficSlice) -> TrafficSlice {
        var s = apply(to: slice)
        if siteHistory == .off { s.site = .notRecorded }
        return s
    }

    /// Site detail at or before this moment must be dropped; nil when nothing expires.
    public func siteCutoff(now: Date) -> Date? {
        switch siteHistory {
        case .off: now
        case .hours(let h): now.addingTimeInterval(-Double(max(h, 0)) * 3600)
        case .keep: nil
        }
    }
}
