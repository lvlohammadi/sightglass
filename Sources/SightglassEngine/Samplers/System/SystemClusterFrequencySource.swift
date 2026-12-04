import CSightglassPrivate
import Foundation
import IOKit

/// Average frequency of the efficiency and performance clusters over a window, from IOReport
/// "CPU Complex Performance States" residency and the DVFS tables in `IODeviceTree:/arm-io/pmgr`
/// (M0, docs/capabilities.md). Works without elevated rights. It costs about nine times the rest
/// of the fast sample, so the sampler reads it only while a view asks for it.
public protocol ClusterFrequencySource: Sendable {
    /// Average active frequency per cluster since the previous call, in hertz. The first call
    /// starts the window and returns unavailable readings.
    func readFrequencies() -> (performance: Reading<Double>, efficiency: Reading<Double>)
}

/// The arithmetic, apart from the system calls, so it can be tested.
public enum ClusterFrequencyCalculator {
    /// Residency-weighted average over the active states. The last `table.count` states map onto
    /// the table in order; earlier states (idle, off) are not active. Nil when the states do not
    /// cover the table or nothing was recorded; 0 active residency gives nil too (an idle
    /// cluster has no running frequency).
    public static func averageActiveHz(residency: [Int64], table: [UInt32]) -> Double? {
        guard !table.isEmpty, residency.count >= table.count else { return nil }
        let active = residency.suffix(table.count)
        let total = active.reduce(Int64(0), +)
        guard total > 0 else { return nil }
        var hz = 0.0
        for (state, time) in zip(table, active) { hz += Double(state) * Double(time) / Double(total) }
        return hz
    }

    /// Residency per cluster kind from the channels of "CPU Complex Performance States".
    ///
    /// Each cluster has two channels: `ECPU`/`PCPU` and `ECPM`/`PCPM`. Only the `…CPM` channel follows
    /// the clock the cores run at. On an M3 Pro under every load tried (one, three and five busy
    /// performance cores), the kernel's cycle counters of busy processes gave 3,575–3,576 MHz while
    /// `PCPM` gave 3,576 MHz and `PCPU` stayed in its top state, 4,056 MHz; summing both, as before,
    /// reported their mean (+6.7%). Channels of one kind (several clusters) are summed state by state;
    /// the `…CPU` channels are used only on a chip that has no `…CPM` channel for that kind.
    public static func residency(_ channels: [(name: String, states: [Int64])]) -> (performance: [Int64], efficiency: [Int64]) {
        func pick(_ prefix: String) -> [Int64] {
            let kind = channels.filter { $0.name.hasPrefix(prefix) }
            let clock = kind.filter { $0.name.contains("CPM") }
            var out: [Int64] = []
            for channel in clock.isEmpty ? kind : clock {
                if out.count < channel.states.count { out += [Int64](repeating: 0, count: channel.states.count - out.count) }
                for (i, v) in channel.states.enumerated() { out[i] += v }
            }
            return out
        }
        return (pick("P"), pick("E"))
    }

    /// Frequencies of a `voltage-states*` property: (hertz, millivolts) pairs of UInt32.
    public static func frequencies(_ data: Data) -> [UInt32] {
        guard data.count % 8 == 0 else { return [] }
        return data.withUnsafeBytes { raw in (0..<(data.count / 8)).map { raw.loadUnaligned(fromByteOffset: $0 * 8, as: UInt32.self) } }
            .filter { $0 > 0 }
    }
}

public final class SystemClusterFrequencySource: ClusterFrequencySource, @unchecked Sendable {
    private let lock = NSLock()
    private let subscription: IOReportSubscriptionRef?
    private let subscribed: CFMutableDictionary?
    private let efficiencyTable: [UInt32]
    private let performanceTable: [UInt32]
    private var previous: (sample: CFDictionary, time: UInt64)?
    private let failure: String?
    /// Seconds; the CPU feed's quiet interval is 10 s in Efficient.
    static let longestWindow: Double = 15

    public init() {
        efficiencyTable = Self.table("voltage-states1-sram")
        performanceTable = Self.table("voltage-states5-sram")
        var subbed: Unmanaged<CFMutableDictionary>?
        guard let channels = IOReportCopyChannelsInGroup("CPU Stats" as CFString, "CPU Complex Performance States" as CFString, 0, 0, 0),
              let desired = CFDictionaryCreateMutableCopy(kCFAllocatorDefault, 0, channels),
              let sub = IOReportCreateSubscription(nil, desired, &subbed, 0, nil), let dict = subbed?.takeRetainedValue() else {
            subscription = nil; subscribed = nil
            failure = "IOReport CPU performance states are not available on this Mac"
            return
        }
        subscription = sub
        subscribed = dict
        failure = efficiencyTable.isEmpty || performanceTable.isEmpty ? "The chip's frequency tables were not found" : nil
    }

    private static func table(_ key: String) -> [UInt32] {
        let pmgr = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/arm-io/pmgr")
        guard pmgr != 0 else { return [] }
        defer { IOObjectRelease(pmgr) }
        guard let data = IOKitSupport.property(pmgr, key) as? Data else { return [] }
        return ClusterFrequencyCalculator.frequencies(data)
    }

    public func readFrequencies() -> (performance: Reading<Double>, efficiency: Reading<Double>) {
        if let failure { return (.unavailable(failure), .unavailable(failure)) }
        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        guard let subscription, let subscribed, let current = IOReportCreateSamples(subscription, subscribed, nil) else {
            return (.unavailable(String(localized: "IOReport did not return a sample", bundle: .sightglass)), .unavailable(String(localized: "IOReport did not return a sample", bundle: .sightglass)))
        }
        let before: (sample: CFDictionary, time: UInt64)? = lock.withLock {
            defer { previous = (current, now) }
            return previous
        }
        // The frequency is read only while a view shows it. A window that reaches back to the
        // last time one did spans time nobody looked at: start a new one instead of averaging over it.
        guard let before, now > before.time, Double(now - before.time) / 1e9 <= Self.longestWindow,
              let delta = IOReportCreateSamplesDelta(before.sample, current, nil) else {
            return (.unavailable(String(localized: "Waiting for a second sample", bundle: .sightglass)), .unavailable(String(localized: "Waiting for a second sample", bundle: .sightglass)))
        }
        var channels: [(name: String, states: [Int64])] = []
        IOReportIterate(delta) { channel in
            guard IOReportChannelGetFormat(channel) == 2 else { return 0 }
            let name = (IOReportChannelGetChannelName(channel) as String?) ?? ""
            // A negative count (a channel that is not a state channel after all) has no states;
            // a range down to it would trap.
            let count = max(0, IOReportStateGetCount(channel))
            var states = [Int64](repeating: 0, count: Int(count))
            for i in 0..<count { states[Int(i)] = IOReportStateGetResidency(channel, i) }
            channels.append((name, states))
            return 0
        }
        let (performance, efficiency) = ClusterFrequencyCalculator.residency(channels)
        func reading(_ residency: [Int64], _ table: [UInt32]) -> Reading<Double> {
            guard !residency.isEmpty else { return .unavailable(String(localized: "No residency for this cluster", bundle: .sightglass)) }
            guard let hz = ClusterFrequencyCalculator.averageActiveHz(residency: residency, table: table) else {
                return .unavailable(String(localized: "The cluster was idle", bundle: .sightglass))
            }
            return .measured(hz)
        }
        return (reading(performance, performanceTable), reading(efficiency, efficiencyTable))
    }
}
