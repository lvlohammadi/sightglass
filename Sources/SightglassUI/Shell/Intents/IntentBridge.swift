import Foundation
import Observation
import SightglassEngine

/// What the app's App Intents (Shortcuts, Spotlight, Siri) can ask and do, for the intents in
/// the app target (`Sources/SightglassApp/Intents.swift`). The running app sets `host` at launch;
/// every call answers from the same model the menu bar shows, so a Shortcut never measures
/// anything of its own.
@MainActor
public enum IntentBridge {
    /// What the bridge needs from the running app.
    @MainActor protocol Host: AnyObject {
        var intentModel: AppModel? { get }
        func intentOpenPanel(_ module: Module)
        func intentOpenWindow(_ area: WindowArea)
    }

    static weak var host: (any Host)?

    public enum Failure: Error, Equatable, CustomStringConvertible {
        case notRunning
        case noSample
        case unknownModule(String)

        public var description: String {
            switch self {
            case .notRunning: String(localized: "Sightglass is not running.")
            case .noSample: String(localized: "Sightglass has not measured anything yet. Try again in a few seconds.")
            case .unknownModule(let name): String(localized: "There is no \(name) panel.")
            }
        }
    }

    /// The module identifiers a panel can be opened by: `overview`, `cpu`, `memory`, …
    public static var moduleIdentifiers: [String] { Module.allCases.map(\.rawValue) }

    /// The latest sample, waiting up to `timeout` for the first one after a launch.
    static func snapshot(timeout: Duration = .seconds(5)) async throws -> Snapshot {
        guard let model = host?.intentModel else { throw Failure.notRunning }
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while model.snapshot == nil, clock.now < deadline { try? await Task.sleep(for: .milliseconds(200)) }
        guard let snapshot = model.snapshot else { throw Failure.noSample }
        return snapshot
    }

    /// "CPU 32%, memory 12.5 GB of 18 GB (normal pressure), GPU 22%, network ↓ 307 KB/s ↑ 51 KB/s".
    /// A figure Sightglass cannot read is left out rather than given as zero.
    public static func vitalsSummary() async throws -> String {
        summary(try await snapshot())
    }

    static func summary(_ s: Snapshot) -> String {
        var parts: [String] = []
        if let cpu = s.cpu.total.value { parts.append(String(localized: "CPU \(Format.percent(cpu))%")) }
        if let used = s.memory.usedBytes.value {
            let total = Format.bytes(s.memory.totalBytes)
            let usedText = Format.bytes(used)
            let memory = String(localized: "memory \(usedText.value) \(usedText.unit) of \(total.value) \(total.unit)")
            if let pressure = s.memory.pressure.value {
                let word = switch pressure {
                case .normal: String(localized: "normal pressure")
                case .warning: String(localized: "high pressure")
                case .critical: String(localized: "critical pressure")
                }
                parts.append(memory + " (" + word + ")")
            } else {
                parts.append(memory)
            }
        }
        if let gpu = s.gpu.utilization.value { parts.append(String(localized: "GPU \(Format.percent(gpu))%")) }
        if let down = s.network.downBytesPerSecond.value, let up = s.network.upBytesPerSecond.value {
            let d = Format.rate(bytesPerSecond: down), u = Format.rate(bytesPerSecond: up)
            parts.append(String(localized: "network ↓ \(d.value) \(d.unit) ↑ \(u.value) \(u.unit)"))
        }
        return parts.isEmpty ? String(localized: "No figure could be read.") : parts.joined(separator: ", ")
    }

    /// The apps using the most CPU now: "Xcode 83% CPU, 2.1 GB". CPU is a share of one core.
    public static func topApps(limit: Int) async throws -> [String] {
        let snapshot = try await snapshot()
        guard let owners = snapshot.attribution?.owners else { throw Failure.noSample }
        return Array(owners
            .sorted { ($0.cpu.value ?? 0) > ($1.cpu.value ?? 0) }
            .prefix(max(1, min(limit, 20)))
            .map { usage in
                let memory = Format.bytes(usage.memoryBytes)
                let cpu = usage.cpu.value.map { Format.cpuPercent($0) + "%" } ?? "—"
                return String(localized: "\(usage.owner.name) \(cpu) CPU, \(memory.value) \(memory.unit)")
            })
    }

    /// Opens a module's panel under its menu bar item.
    public static func openPanel(_ identifier: String) throws {
        guard let host else { throw Failure.notRunning }
        guard let module = Module(rawValue: identifier) else { throw Failure.unknownModule(identifier) }
        host.intentOpenPanel(module)
    }

    /// Opens the Timeline area with Rewind at `minutesAgo` within the last hour, paused there.
    public static func rewind(minutesAgo: Int) throws {
        guard let host else { throw Failure.notRunning }
        RewindRequest.shared.post(minutesAgo: minutesAgo)
        host.intentOpenWindow(.timeline)
    }

    /// Opens Packages in the main window, whose Updates section lists app updates.
    public static func showUpdates() throws {
        guard let host else { throw Failure.notRunning }
        host.intentOpenWindow(.packages)
    }
}

/// A Rewind position asked for from outside the panel (a Shortcut). The Rewind control takes it
/// when it appears or when it changes.
@MainActor @Observable
final class RewindRequest {
    static let shared = RewindRequest()
    /// Minutes before now, 0...60, and a counter so the same request twice is seen twice.
    private(set) var pending: (minutesAgo: Int, id: Int)?
    private var count = 0

    func post(minutesAgo: Int) {
        count += 1
        pending = (min(60, max(0, minutesAgo)), count)
    }

    /// The fraction of the last hour to seek to, once; nil when nothing is asked.
    func take() -> Double? {
        guard let pending else { return nil }
        self.pending = nil
        return 1 - Double(pending.minutesAgo) / 60
    }
}
