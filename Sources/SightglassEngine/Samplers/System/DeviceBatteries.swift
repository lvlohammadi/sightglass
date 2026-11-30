import Foundation
import IOKit

/// A connected Bluetooth device and its battery, as macOS reports it without any permission:
/// the HID battery property of Apple's keyboards, mice and trackpads (IOKit), and the levels
/// `system_profiler SPBluetoothDataType` lists for connected devices (headphones with their left,
/// right and case levels). A device that reports no level is kept, with the reason.
public struct DeviceBattery: Sendable, Equatable, Identifiable {
    public enum Kind: String, Sendable, Equatable {
        case keyboard, mouse, trackpad, headphones, other

        /// From system_profiler's minor type ("Keyboard", "Mouse", "Headphones", "Headset", …).
        init(minorType: String?, name: String) {
            let text = ((minorType ?? "") + " " + name).lowercased()
            if text.contains("trackpad") { self = .trackpad }
            else if text.contains("keyboard") { self = .keyboard }
            else if text.contains("mouse") { self = .mouse }
            else if text.contains("headphone") || text.contains("headset") || text.contains("airpods") { self = .headphones }
            else { self = .other }
        }
    }

    /// One level: the whole device, or one part of it ("Left", "Right", "Case").
    public struct Level: Sendable, Equatable {
        public var part: String?
        public var fraction: Double
        public init(part: String?, fraction: Double) { self.part = part; self.fraction = fraction }
    }

    public var name: String
    public var kind: Kind
    /// Empty when the device does not report a level; `reason` then says so.
    public var levels: [Level]
    public var reason: String?

    public var id: String { name }

    public init(name: String, kind: Kind, levels: [Level], reason: String? = nil) {
        self.name = name; self.kind = kind; self.levels = levels; self.reason = reason
    }

    /// The lowest level, the one that runs out first.
    public var lowest: Double? { levels.map(\.fraction).min() }
}

public enum DeviceBatteryParser {
    static let noLevel = "This device does not report its battery to macOS"

    /// "52%" → 0.52; anything else → nil.
    static func fraction(_ text: Any?) -> Double? {
        if let number = text as? NSNumber { return min(1, max(0, number.doubleValue / 100)) }
        guard let text = text as? String else { return nil }
        let digits = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "%", with: "")
        return Double(digits).map { min(1, max(0, $0 / 100)) }
    }

    /// Connected devices from `system_profiler SPBluetoothDataType -json`.
    public static func systemProfiler(_ data: Data) -> [DeviceBattery] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let controllers = root["SPBluetoothDataType"] as? [[String: Any]] else { return [] }
        var out: [DeviceBattery] = []
        for controller in controllers {
            for group in (controller["device_connected"] as? [[String: Any]]) ?? [] {
                for (name, value) in group {
                    guard let info = value as? [String: Any] else { continue }
                    let kind = DeviceBattery.Kind(minorType: info["device_minorType"] as? String, name: name)
                    var levels: [DeviceBattery.Level] = []
                    if let main = fraction(info["device_batteryLevelMain"]) ?? fraction(info["device_batteryLevel"]) {
                        levels.append(.init(part: nil, fraction: main))
                    }
                    for (key, part) in [("device_batteryLevelLeft", "Left"), ("device_batteryLevelRight", "Right"),
                                        ("device_batteryLevelCase", "Case")] {
                        if let level = fraction(info[key]) { levels.append(.init(part: part, fraction: level)) }
                    }
                    out.append(DeviceBattery(name: name, kind: kind, levels: levels, reason: levels.isEmpty ? noLevel : nil))
                }
            }
        }
        return out
    }

    /// Devices from the HID services' properties (`Product`, `BatteryPercent`, `Transport`).
    /// The built-in keyboard and trackpad have no battery of their own and are left out.
    public static func hid(_ services: [[String: Any]]) -> [DeviceBattery] {
        services.compactMap { properties in
            guard let name = properties["Product"] as? String, !name.isEmpty,
                  (properties["Transport"] as? String)?.lowercased() != "fifo",
                  !name.lowercased().contains("internal") else { return nil }
            let level = fraction(properties["BatteryPercent"])
            return DeviceBattery(name: name, kind: DeviceBattery.Kind(minorType: nil, name: name),
                                 levels: level.map { [.init(part: nil, fraction: $0)] } ?? [],
                                 reason: level == nil ? noLevel : nil)
        }
    }

    /// One entry per device name; a reported level wins over a device without one, and the
    /// part levels (left, right, case) over a single level.
    public static func merge(_ lists: [DeviceBattery]...) -> [DeviceBattery] {
        var byName: [String: DeviceBattery] = [:]
        var order: [String] = []
        for device in lists.joined() {
            if let existing = byName[device.name] {
                if device.levels.count > existing.levels.count { byName[device.name] = device }
            } else {
                byName[device.name] = device
                order.append(device.name)
            }
        }
        return order.compactMap { byName[$0] }
    }
}

/// Reads both sources. Each call runs `system_profiler` once (about 0.1 s), so callers read
/// it rarely and only while a view shows the result.
public struct DeviceBatteryReader: Sendable {
    public init() {}

    public func read() -> [DeviceBattery] {
        DeviceBatteryParser.merge(DeviceBatteryParser.hid(Self.hidServices()), DeviceBatteryParser.systemProfiler(Self.profiler()))
    }

    static func hidServices() -> [[String: Any]] {
        IOKitSupport.services(matchingClass: "AppleDeviceManagementHIDEventService").map { service in
            defer { IOObjectRelease(service) }
            var out: [String: Any] = [:]
            for key in ["Product", "BatteryPercent", "Transport"] {
                if let value = IOKitSupport.property(service, key) { out[key] = value }
            }
            return out
        }
    }

    static func profiler() -> Data {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        process.arguments = ["SPBluetoothDataType", "-json"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return Data() }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return process.terminationStatus == 0 ? data : Data()
    }
}
