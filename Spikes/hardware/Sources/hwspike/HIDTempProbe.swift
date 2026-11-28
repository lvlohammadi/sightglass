import CPrivate
import Foundation
import IOKit

let kHIDEventTypeTemperature: Int64 = 15
let kHIDEventFieldTemperatureLevel: Int32 = 15 << 16

/// Holds the HID event system client and the matched temperature services (create once, reuse).
final class HIDTemperatureReader {
    let client: IOHIDEventSystemClient
    let services: [IOHIDServiceClient]
    let names: [String]

    init?() {
        guard let c = IOHIDEventSystemClientCreate(kCFAllocatorDefault) else { return nil }
        // AppleVendor usage page 0xff00, usage 5 = temperature sensor.
        let match: [String: Any] = ["PrimaryUsagePage": 0xff00, "PrimaryUsage": 5]
        _ = IOHIDEventSystemClientSetMatching(c, match as CFDictionary)
        guard let list = IOHIDEventSystemClientCopyServices(c) as? [IOHIDServiceClient] else { return nil }
        client = c
        services = list
        names = list.map { (IOHIDServiceClientCopyProperty($0, "Product" as CFString) as? String) ?? "?" }
    }

    /// Celsius, nil when the service returns no event.
    func read(_ index: Int) -> Double? {
        guard let event = IOHIDServiceClientCopyEvent(services[index], kHIDEventTypeTemperature, 0, 0) else { return nil }
        return IOHIDEventGetFloatValue(event, kHIDEventFieldTemperatureLevel)
    }

    func readAll() -> [Double?] { services.indices.map { read($0) } }
}

func probeHIDTemperatures() {
    section("6a. Temperatures via HID event system")
    guard let reader = HIDTemperatureReader() else {
        unavailable("IOHIDEventSystemClient", "create or CopyServices returned nil")
        return
    }
    print("  \(reader.services.count) temperature services (PrimaryUsagePage 0xff00, PrimaryUsage 5)")
    let values = reader.readAll()
    var withValue = 0
    for (i, name) in reader.names.enumerated() {
        if let v = values[i] {
            withValue += 1
            print(String(format: "    [%2d] %-28@ %.2f °C", i, name, v))
        } else {
            print(String(format: "    [%2d] %-28@ <no event>", i, name))
        }
    }
    print("  sensors returning a value: \(withValue)/\(reader.services.count)")
    // Group by name prefix to help the mapping.
    let groups = Dictionary(grouping: zip(reader.names, values).compactMap { n, v in v.map { (n, $0) } }) { pair -> String in
        let n = pair.0
        if n.hasPrefix("PMU tdie") { return "PMU tdie*" }
        if n.hasPrefix("PMU tdev") { return "PMU tdev*" }
        if n.hasPrefix("PMU2 tdie") { return "PMU2 tdie*" }
        if n.hasPrefix("PMU2 tdev") { return "PMU2 tdev*" }
        return n
    }
    for (k, v) in groups.sorted(by: { $0.key < $1.key }) {
        let vals = v.map(\.1)
        print(String(format: "    group %-26@ n=%d min=%.1f max=%.1f avg=%.1f", k, vals.count, vals.min()!, vals.max()!, vals.reduce(0, +) / Double(vals.count)))
    }
    bench("HID read ALL temperature sensors (\(reader.services.count))") { _ = reader.readAll() }
    if !reader.services.isEmpty {
        bench("HID read ONE temperature sensor") { _ = reader.read(0) }
    }
    bench("HID create client + match + copy services (one-off)", iterations: 200) { _ = HIDTemperatureReader() }
}
