import Foundation
import Testing
@testable import SightglassEngine

@Suite("Bluetooth device batteries")
struct DeviceBatteryTests {
    static let profiler = Data("""
    {"SPBluetoothDataType":[{"controller_properties":{},
      "device_connected":[
        {"Example Buds":{"device_minorType":"Headphones","device_batteryLevelLeft":"100%","device_batteryLevelRight":"96%","device_batteryLevelCase":"52%"}},
        {"Example Keyboard":{"device_minorType":"Keyboard","device_batteryLevelMain":"81%"}},
        {"Example Headset":{"device_minorType":"Headset"}}],
      "device_not_connected":[{"Away Mouse":{"device_minorType":"Mouse","device_batteryLevelMain":"40%"}}]}]}
    """.utf8)

    @Test func connectedDevicesOnlyWithEveryPart() {
        let devices = DeviceBatteryParser.systemProfiler(Self.profiler)
        #expect(devices.map(\.name).sorted() == ["Example Buds", "Example Headset", "Example Keyboard"])
        let buds = devices.first { $0.name == "Example Buds" }
        #expect(buds?.kind == .headphones)
        #expect(buds?.levels == [.init(part: "Left", fraction: 1), .init(part: "Right", fraction: 0.96), .init(part: "Case", fraction: 0.52)])
        #expect(buds?.lowest == 0.52)
        let headset = devices.first { $0.name == "Example Headset" }
        #expect(headset?.levels.isEmpty == true)
        #expect(headset?.reason == "This device does not report its battery to macOS")
        #expect(devices.first { $0.name == "Example Keyboard" }?.levels == [.init(part: nil, fraction: 0.81)])
    }

    @Test func hidSkipsBuiltInAndKeepsSilentDevices() {
        let devices = DeviceBatteryParser.hid([
            ["Product": "Apple Internal Keyboard / Trackpad", "Transport": "FIFO"],
            ["Product": "Example Trackpad", "BatteryPercent": NSNumber(value: 67), "Transport": "Bluetooth"],
            ["Product": "Example Mouse", "Transport": "Bluetooth"],
        ])
        #expect(devices.map(\.name) == ["Example Trackpad", "Example Mouse"])
        #expect(devices[0].kind == .trackpad && devices[0].levels == [.init(part: nil, fraction: 0.67)])
        #expect(devices[1].levels.isEmpty && devices[1].reason != nil)
    }

    @Test func mergeKeepsTheRicherReport() {
        let silent = DeviceBattery(name: "Example Mouse", kind: .mouse, levels: [], reason: "x")
        let level = DeviceBattery(name: "Example Mouse", kind: .mouse, levels: [.init(part: nil, fraction: 0.5)])
        #expect(DeviceBatteryParser.merge([silent], [level]) == [level])
        #expect(DeviceBatteryParser.merge([level], [silent]) == [level])
    }

    @Test func malformedInputGivesNothing() {
        #expect(DeviceBatteryParser.systemProfiler(Data("not json".utf8)).isEmpty)
        #expect(DeviceBatteryParser.fraction("—") == nil)
        #expect(DeviceBatteryParser.fraction("140%") == 1)
    }

    @Test func liveReadDoesNotFail() {
        let devices = DeviceBatteryReader().read()
        for device in devices { #expect(device.levels.isEmpty == (device.reason != nil)) }
        print("device batteries on this Mac: \(devices.count) devices, \(devices.filter { !$0.levels.isEmpty }.count) with a level")
    }
}
