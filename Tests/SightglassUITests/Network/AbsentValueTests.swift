import Foundation
@testable import SightglassAI
import SightglassEngine
@testable import SightglassNetwork
@testable import SightglassUI
import Testing

@MainActor @Suite struct AbsentValueTests {
    func model(loaded: Reading<Bool>, memory: Reading<UInt64>) -> LocalModel {
        LocalModel(name: "demo-model", loaded: loaded, sizeBytes: .measured(4_000_000_000), memoryHeldBytes: memory, unloadsAt: nil,
                   untilUnloadSeconds: .unavailable("Not loaded"), keptLoaded: false, contextLength: nil, quantization: nil,
                   parameterSize: nil, type: nil, gpuBytes: .unavailable("Not reported"))
    }

    @Test func unloadedOrUnknownModelMemoryIsADashWithAReason() {
        let unloaded = AIRows.memoryHeld(model(loaded: .measured(false), memory: .measured(0)))
        #expect(unloaded.text == "—" && unloaded.state == .unavailable(String(localized: "Not loaded")))
        let unknown = AIRows.memoryHeld(model(loaded: .unavailable("No answer"), memory: .measured(0)))
        #expect(unknown.text == "—")
        let unreported = AIRows.memoryHeld(model(loaded: .measured(true), memory: .unavailable("The server does not say")))
        #expect(unreported.state == .unavailable("The server does not say"))
        let held = AIRows.memoryHeld(model(loaded: .measured(true), memory: .measured(5_000_000_000)))
        #expect(held.text != "—" && held.state == .measured)
    }

    @Test func rowsForThingsThatMovedNothingAreLeftOut() {
        let quiet = AppRef(key: "app:quiet", name: "Quiet", kind: .app)
        let busy = AppRef(key: "app:busy", name: "Busy", kind: .app)
        let site = Site(key: "addr:203.0.113.1", label: "203.0.113.1", hostName: nil, address: IPAddress("203.0.113.1"), nameSource: nil, role: nil, isEstimated: false)
        let report = TrafficReport.build(range: DateInterval(start: .distantPast, end: .distantFuture), covered: nil, windowSeconds: nil, slices: [
            TrafficSlice(app: quiet, site: site, interface: "en0", interfaceKind: .physical, transport: .tcp, isIPv6: false, amount: .zero),
            TrafficSlice(app: busy, site: site, interface: "en0", interfaceKind: .physical, transport: .tcp, isIPv6: false, amount: TrafficAmount(rxBytes: 10)),
        ], interfaces: [], scope: .external, grouping: .fullName, attributionAvailable: true)
        #expect(NetworkRows.apps(live: nil, range: report).map(\.name) == ["Busy"])
        #expect(NetworkRows.sites(live: nil, range: report).count == 1)
    }

    @Test func aPeriodWithNothingRecordedIsADash() {
        let empty = UsagePeriod(label: "Today", total: .zero, byInterface: [], since: nil)
        #expect(NetworkRows.periodTotal(empty).text == "—")
        let recorded = UsagePeriod(label: "Today", total: TrafficAmount(rxBytes: 2_000_000), byInterface: [], since: Date())
        #expect(NetworkRows.periodTotal(recorded).text != "—")
    }
}
