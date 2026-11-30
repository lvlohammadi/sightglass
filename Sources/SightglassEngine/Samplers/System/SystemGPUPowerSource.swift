import CSightglassPrivate
import Foundation

/// The GPU's power from IOReport's `GPU Energy` channel (Energy Model group): energy used over the
/// window divided by its length. The one channel of that group that moves on this chip family
/// (docs/capabilities.md); the CPU, ANE and DRAM channels stay frozen and are not used.
public protocol GPUPowerSource: Sendable {
    /// Average GPU power since the previous call, in watts. The first call starts the window.
    func readGPUPower() -> Reading<Double>
}

public final class SystemGPUPowerSource: GPUPowerSource, @unchecked Sendable {
    private let lock = NSLock()
    private let subscription: IOReportSubscriptionRef?
    private let subscribed: CFMutableDictionary?
    private var previous: (sample: CFDictionary, time: UInt64)?
    private let failure: String?
    /// Seconds; the GPU feed's quiet interval is 10 s in Efficient.
    static let longestWindow: Double = 15

    public init() {
        var subbed: Unmanaged<CFMutableDictionary>?
        guard let all = IOReportCopyChannelsInGroup("Energy Model" as CFString, nil, 0, 0, 0),
              let desired = CFDictionaryCreateMutableCopy(kCFAllocatorDefault, 0, all),
              let sub = IOReportCreateSubscription(nil, desired, &subbed, 0, nil), let dict = subbed?.takeRetainedValue() else {
            subscription = nil; subscribed = nil
            failure = "IOReport's energy model is not available on this Mac"
            return
        }
        subscription = sub
        subscribed = dict
        failure = nil
    }

    public func readGPUPower() -> Reading<Double> {
        if let failure { return .unavailable(failure) }
        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        guard let subscription, let subscribed, let current = IOReportCreateSamples(subscription, subscribed, nil) else {
            return .unavailable(String(localized: "IOReport did not return a sample", bundle: .sightglass))
        }
        let before = lock.withLock {
            defer { previous = (current, now) }
            return previous
        }
        // A window much longer than the GPU feed's slowest interval spans time nobody looked at:
        // start a new one instead of averaging over it.
        guard let before, now > before.time, Double(now - before.time) / 1e9 <= Self.longestWindow,
              let delta = IOReportCreateSamplesDelta(before.sample, current, nil) else {
            return .unavailable(String(localized: "Waiting for a second sample", bundle: .sightglass))
        }
        var channels: [GPUEnergyCalculator.Channel] = []
        IOReportIterate(delta) { channel in
            guard IOReportChannelGetFormat(channel) == 1 else { return 0 }
            channels.append(.init(name: (IOReportChannelGetChannelName(channel) as String?) ?? "",
                                  unit: (IOReportChannelGetUnitLabel(channel) as String?) ?? "",
                                  value: IOReportSimpleGetIntegerValue(channel, 0)))
            return 0
        }
        return GPUEnergyCalculator.watts(channels, seconds: Double(now - before.time) / 1e9)
    }

    /// Every simple channel of the group over `seconds`, for the capability probe.
    public func probe(seconds: Double) -> [GPUEnergyCalculator.Channel] {
        guard let subscription, let subscribed, let a = IOReportCreateSamples(subscription, subscribed, nil) else { return [] }
        Thread.sleep(forTimeInterval: seconds)
        guard let b = IOReportCreateSamples(subscription, subscribed, nil), let delta = IOReportCreateSamplesDelta(a, b, nil) else { return [] }
        var out: [GPUEnergyCalculator.Channel] = []
        IOReportIterate(delta) { channel in
            guard IOReportChannelGetFormat(channel) == 1 else { return 0 }
            out.append(.init(name: (IOReportChannelGetChannelName(channel) as String?) ?? "",
                             unit: (IOReportChannelGetUnitLabel(channel) as String?) ?? "",
                             value: IOReportSimpleGetIntegerValue(channel, 0)))
            return 0
        }
        return out
    }
}

/// The arithmetic, apart from IOReport, so it is tested.
public enum GPUEnergyCalculator {
    public struct Channel: Sendable, Equatable {
        public var name: String
        public var unit: String
        public var value: Int64
        public init(name: String, unit: String, value: Int64) { self.name = name; self.unit = unit; self.value = value }
    }

    /// Joules per unit label; nil for a unit this does not know (the reading is then unavailable).
    static func joules(perUnit unit: String) -> Double? {
        switch unit.trimmingCharacters(in: .whitespaces).lowercased() {
        case "nj": 1e-9
        case "uj", "µj": 1e-6
        case "mj": 1e-3
        case "j": 1
        default: nil
        }
    }

    /// Watts from the `GPU Energy` channel's energy over the window. Measured: the counter is the
    /// GPU's own energy accounting, read twice and divided by the time between the reads.
    public static func watts(_ channels: [Channel], seconds: Double) -> Reading<Double> {
        guard seconds > 0 else { return .unavailable(String(localized: "No time passed between samples", bundle: .sightglass)) }
        guard let gpu = channels.first(where: { $0.name == "GPU Energy" }) else {
            return .unavailable(String(localized: "This Mac has no GPU energy channel", bundle: .sightglass))
        }
        guard let scale = joules(perUnit: gpu.unit) else { return .unavailable(String(localized: "Unknown GPU energy unit \(gpu.unit)", bundle: .sightglass)) }
        guard gpu.value >= 0 else { return .unavailable(String(localized: "The GPU energy counter went backwards", bundle: .sightglass)) }
        return .measured(Double(gpu.value) * scale / seconds)
    }
}
