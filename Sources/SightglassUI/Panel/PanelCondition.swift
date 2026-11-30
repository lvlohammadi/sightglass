import Foundation
import SightglassEngine
import SwiftUI

/// Whether a module panel's figures are current (DESIGN.md 9, states). A failed panel shows
/// one line saying why and Retry instead of a layout full of dashes; a stale one keeps its
/// held figures, dimmed, under a line saying since when.
enum PanelCondition: Equatable {
    case live
    /// `paused`: the user paused sampling; otherwise the source stopped answering.
    case stale(since: Date, paused: Bool = false)
    case failed(reason: String)
}

extension AppModel {
    /// The condition of `module`'s panel: stale while sampling is paused, failed when the
    /// module's main reading cannot be read at all (not merely zero or not yet sampled).
    func condition(for module: Module) -> PanelCondition {
        guard let s = snapshot else { return .live }
        if isPaused { return .stale(since: s.timestamp, paused: true) }
        func failed<T>(_ reading: Reading<T>) -> PanelCondition {
            guard case .unavailable(let reason) = reading else { return .live }
            return .failed(reason: reason.isEmpty ? String(localized: "This Mac did not report it") : reason)
        }
        switch module {
        case .cpu: return failed(s.cpu.total)
        case .memory: return failed(s.memory.usedBytes)
        case .network: return failed(s.network.downBytesPerSecond)
        case .disk:
            guard s.disk.volumes.isEmpty else { return .live }
            return failed(s.disk.readBytesPerSecond) == .live ? .live
                : .failed(reason: s.disk.readBytesPerSecond.reason ?? String(localized: "No volume could be read"))
        case .power:
            guard !s.battery.systemPowerWatts.isAvailable, !s.thermal.cpuTemperatureCelsius.isAvailable else { return .live }
            return .failed(reason: s.battery.systemPowerWatts.reason ?? String(localized: "Power and temperatures could not be read"))
        case .overview, .developer, .ai:
            // Overview shows every module's state in its own cards; Developer and AI have
            // their own stores and say their state in their panels.
            return .live
        }
    }

    /// Reads again now: resumes a paused engine, or restarts its sources after a failure.
    func retry() {
        if isPaused { setPaused(false); return }
        Task { [sampler] in
            await sampler.pause()
            await sampler.start()
        }
    }
}

/// The line under a panel's header for a stale or failed panel, with Retry.
struct PanelConditionLine: View {
    var condition: PanelCondition
    var retry: () -> Void

    var body: some View {
        switch condition {
        case .live:
            EmptyView()
        case .stale(let since, let paused):
            let time = since.formatted(date: .omitted, time: .shortened)
            RetryNote(text: paused ? String(localized: "Paused · figures from \(time)") : String(localized: "Not updated since \(time)"),
                      tone: .warn, retry: retry)
        case .failed(let reason):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Tokens.Palette.warn)
                    .accessibilityHidden(true)
                RetryNote(text: reason, retry: retry)
            }
            .padding(.vertical, 10).padding(.horizontal, 10)
            .card(radius: 10)
        }
    }
}

extension StoreState {
    /// A module store's state as its panel's condition.
    var panelCondition: PanelCondition {
        switch self {
        case .stale(let since): .stale(since: since)
        case .unavailable(let reason): .failed(reason: reason)
        case .idle, .loading, .ready: .live
        }
    }
}

extension Format {
    /// Text whose figures never break from their units or from each other: "2 h 2 m",
    /// "386 MB/h" and "1.5 GB" stay on one line wherever the sentence wraps.
    static func unbreakable(_ text: String) -> String {
        let units = "(?:h|m|s|min|d|ms|%|°C|K?B|[KMGT]B(?:/[smh])?|W|Wh|Mb/s|GB/h|MB/h)"
        var out = text
        // A number and its unit; then a duration's parts ("2 h" + "2 m").
        out = out.replacingOccurrences(of: "(\\d)\\s(\(units))(?=\\b|\\s|[,.)]|$)", with: "$1\u{00A0}$2", options: .regularExpression)
        out = out.replacingOccurrences(of: "(\\d\u{00A0}[hmd])\\s(\\d)", with: "$1\u{00A0}$2", options: .regularExpression)
        // A compound unit stays whole: "%/h", "MB/h" never break after the slash.
        out = out.replacingOccurrences(of: "([%A-Za-z])/([A-Za-z])", with: "$1/\u{2060}$2", options: .regularExpression)
        return out
    }
}
