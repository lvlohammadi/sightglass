import Foundation
import Testing
@testable import SightglassEngine
@testable import SightglassUI

@Suite("Device batteries model") @MainActor
struct DeviceBatteriesModelTests {
    /// No device connected, or system_profiler failing (it then gives no output): an empty
    /// list, which the view shows as "No Bluetooth device with a battery is connected".
    @Test func nothingConnectedIsAnEmptyListNotAnError() async {
        let model = DeviceBatteriesModel(read: { DeviceBatteryParser.merge(DeviceBatteryParser.hid([]), DeviceBatteryParser.systemProfiler(Data())) })
        #expect(model.devices == nil)
        await model.refresh()
        #expect(model.devices == [])
    }

    @Test func aSilentDeviceKeepsItsReason() async {
        let silent = DeviceBattery(name: "Example Headset", kind: .headphones, levels: [], reason: "This device does not report its battery to macOS")
        let model = DeviceBatteriesModel(read: { [silent] })
        await model.refresh()
        #expect(model.devices?.first?.lowest == nil)
        #expect(model.devices?.first?.reason?.isEmpty == false)
    }

    @Test func readsOnlyWhileShown() {
        let model = DeviceBatteriesModel(read: { [] })
        #expect(!model.isActive)
        model.activate(); model.activate()
        #expect(model.isActive)
        model.deactivate()
        #expect(model.isActive)
        model.deactivate()
        #expect(!model.isActive)
    }
}
