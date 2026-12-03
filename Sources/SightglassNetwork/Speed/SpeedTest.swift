import Darwin
import Foundation
import SightglassEngine
import Synchronization

/// One run of the system's `networkQuality` tool.
public struct SpeedTestResult: Sendable, Codable, Equatable {
    public var startedAt: Date?
    public var endedAt: Date?
    /// Bits per second.
    public var downloadBitsPerSecond: Double?
    public var uploadBitsPerSecond: Double?
    /// Round trips per minute under load (Apple's "responsiveness").
    public var responsivenessRPM: Double?
    /// Idle round-trip time, milliseconds.
    public var baseRTTMilliseconds: Double?
    public var downloadBytes: UInt64?
    public var uploadBytes: UInt64?
    /// The interface the test ran over, as the tool reports it.
    public var interface: String?
    /// The server it used.
    public var endpoint: String?
    /// The tool saw a proxy in the path ("proxied"), as when a local proxy app is on.
    public var proxied: Bool
    public var osVersion: String?

    /// Notes that change how to read the numbers.
    public var caveats: [String] {
        var notes: [String] = []
        if proxied { notes.append("The test went through a proxy; the numbers include the proxy and whatever it tunnels through.") }
        if interface == "lo0" { notes.append("The tool reports the loopback interface: it talked to a proxy on this Mac, not straight to the server.") }
        return notes
    }
}

/// Runs `networkQuality -c` on demand. It loads the connection for about 15 seconds and sends real
/// traffic to Apple's servers, so it never runs on its own.
public struct SpeedTestRunner: Sendable {
    public static let toolPath = "/usr/bin/networkQuality"
    public var interface: String?

    /// Creates a runner; optionally bound to one interface (`-I`).
    public init(interface: String? = nil) { self.interface = interface }

    /// Runs the test and parses its machine-readable output. Blocking.
    public func run(timeout: TimeInterval = 60) -> Reading<SpeedTestResult> {
        execute(timeout: timeout, started: { _ in }, finished: {})
    }

    /// Runs the test off the calling task and stops the tool when that task is cancelled, so a
    /// test nobody waits for no longer loads the connection.
    public func runCancellable(timeout: TimeInterval = 60) async -> Reading<SpeedTestResult> {
        // The tool's pid while it runs, and whether it was told to stop.
        let child = Mutex<(pid: Int32?, stopped: Bool)>((nil, false))
        let runner = self
        let result = await withTaskCancellationHandler {
            await Task.detached {
                runner.execute(timeout: timeout, started: { pid in
                    let stopNow = child.withLock { state -> Bool in
                        state.pid = pid
                        return state.stopped
                    }
                    if stopNow { kill(pid, SIGTERM) }             // cancelled before the tool started
                }, finished: {
                    child.withLock { $0.pid = nil }
                })
            }.value
        } onCancel: {
            child.withLock { state in
                state.stopped = true
                if let pid = state.pid { kill(pid, SIGTERM) }     // only ever the child started here
            }
        }
        if child.withLock({ $0.stopped }) {
            return .unavailable(String(localized: "The speed test was stopped", bundle: .sightglass))
        }
        return result
    }

    /// Runs the tool. `started` gets its pid once it runs; `finished` is called when it has exited.
    private func execute(timeout: TimeInterval, started: (Int32) -> Void, finished: () -> Void) -> Reading<SpeedTestResult> {
        guard FileManager.default.isExecutableFile(atPath: Self.toolPath) else {
            return .unavailable(String(localized: "networkQuality is not on this Mac", bundle: .sightglass))
        }
        // -M caps the tool's own run time, so reading its output cannot hang.
        var arguments = ["-c", "-M", String(Int(max(10, timeout)))]
        if let interface { arguments += ["-I", interface] }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: Self.toolPath)
        process.arguments = arguments
        let out = Pipe()
        let err = Pipe()
        process.standardOutput = out
        process.standardError = err
        do { try process.run() } catch { return .unavailable(String(localized: "networkQuality could not start: \(error.localizedDescription)", bundle: .sightglass)) }
        started(process.processIdentifier)
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        finished()
        guard process.terminationStatus == 0 else {
            let message = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return .unavailable("networkQuality failed (exit \(process.terminationStatus))\(message.isEmpty ? "" : ": \(message)")")
        }
        guard let result = Self.parse(data) else { return .unavailable(String(localized: "networkQuality's output could not be read", bundle: .sightglass)) }
        return .measured(result)
    }

    /// Parses `networkQuality -c` JSON.
    public static func parse(_ data: Data) -> SpeedTestResult? {
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        func double(_ k: String) -> Double? { (o[k] as? NSNumber)?.doubleValue }
        func uint(_ k: String) -> UInt64? { (o[k] as? NSNumber)?.uint64Value }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        func date(_ k: String) -> Date? { (o[k] as? String).flatMap(formatter.date(from:)) }
        let other = o["other"] as? [String: Any]
        let proxyState = other?["proxy_state"] as? [String: Any]
        let responsiveness = double("responsiveness") ?? double("dl_responsiveness")
        guard double("dl_throughput") != nil || double("ul_throughput") != nil || responsiveness != nil else { return nil }
        return SpeedTestResult(
            startedAt: date("start_date"), endedAt: date("end_date"),
            downloadBitsPerSecond: double("dl_throughput"), uploadBitsPerSecond: double("ul_throughput"),
            responsivenessRPM: responsiveness, baseRTTMilliseconds: double("base_rtt"),
            downloadBytes: uint("dl_bytes_transferred"), uploadBytes: uint("ul_bytes_transferred"),
            interface: o["interface_name"] as? String, endpoint: o["test_endpoint"] as? String,
            proxied: (proxyState?["proxied"] as? NSNumber).map { $0.intValue > 0 } ?? false,
            osVersion: o["os_version"] as? String)
    }
}

/// The last speed test results, newest last. Codable so the history store can keep it.
public struct SpeedTestHistory: Sendable, Codable, Equatable {
    public private(set) var results: [SpeedTestResult] = []
    public let capacity: Int

    /// Creates a history keeping up to `capacity` results.
    public init(capacity: Int = 20) { self.capacity = max(1, capacity) }

    /// Adds a result, dropping the oldest beyond the capacity.
    public mutating func add(_ result: SpeedTestResult) {
        results.append(result)
        if results.count > capacity { results.removeFirst(results.count - capacity) }
    }
}
