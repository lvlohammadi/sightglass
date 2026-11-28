import Foundation
import IOKit

/// Disk and GPU counters read through IOKit by this tool's own code, cheap enough to sample
/// every 10 ms. They are the same counters Sightglass reads, so comparisons against them check
/// Sightglass's window and arithmetic; `iostat` and `ioreg` provide the independent view.
final class IORegistryReader: @unchecked Sendable {
    private var drivers: [io_object_t] = []
    private var accelerator: io_object_t = 0

    init() {
        drivers = Self.services("IOBlockStorageDriver")
        accelerator = Self.services("IOAccelerator").first ?? 0
    }

    deinit {
        drivers.forEach { IOObjectRelease($0) }
        if accelerator != 0 { IOObjectRelease(accelerator) }
    }

    private static func services(_ name: String) -> [io_object_t] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(name), &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var out: [io_object_t] = []
        while case let s = IOIteratorNext(iterator), s != 0 { out.append(s) }
        return out
    }

    private static func dictionary(_ entry: io_object_t, _ key: String) -> [String: Any]? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any]
    }

    func diskTotals() -> (read: Double, written: Double)? {
        var r = 0.0, w = 0.0, found = false
        for d in drivers {
            guard let stats = Self.dictionary(d, "Statistics") else { continue }
            found = true
            r += (stats["Bytes (Read)"] as? NSNumber)?.doubleValue ?? 0
            w += (stats["Bytes (Write)"] as? NSNumber)?.doubleValue ?? 0
        }
        return found ? (r, w) : nil
    }

    func gpu() -> (utilization: Double?, memory: Double?) {
        guard accelerator != 0, let stats = Self.dictionary(accelerator, "PerformanceStatistics") else { return (nil, nil) }
        return ((stats["Device Utilization %"] as? NSNumber).map { $0.doubleValue / 100 },
                (stats["In use system memory"] as? NSNumber)?.doubleValue)
    }
}
