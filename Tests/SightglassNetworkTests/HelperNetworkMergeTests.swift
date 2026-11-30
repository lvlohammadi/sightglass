import Foundation
import SightglassEngine
import SightglassHelperKit
@testable import SightglassNetwork
import Synchronization
import Testing

private func row(_ pid: Int32, rx: UInt64, tx: UInt64 = 0, interface: String? = "en0", since: UInt64 = 1) -> HelperProcessNetwork {
    HelperProcessNetwork(pid: pid, uniqueProcessID: UInt64(pid), uid: 0, name: "daemon\(pid)", interface: interface, provider: "tcp",
                         rxBytes: rx, txBytes: tx, sinceMicroseconds: since)
}

/// Returns its rows once each.
private final class ScriptedOthers: OtherAccountsNetworkSource {
    private let queue = Mutex<[[OtherAccountTraffic]]>([])
    func push(_ rows: [OtherAccountTraffic]) { queue.withLock { $0.append(rows) } }
    func poll() -> [OtherAccountTraffic] { queue.withLock { $0.isEmpty ? [] : $0.removeFirst() } }
}

@Suite struct HelperNetworkMergeTests {
    @Test func theFirstAnswerOnlySetsTheBaseline() {
        let (first, baseline) = HelperNetworkSource.deltas(previous: nil, rows: [row(88, rx: 5_000)], since: 1, takenAt: 10)
        #expect(first.isEmpty && baseline.totals.count == 1)
        let (second, _) = HelperNetworkSource.deltas(previous: baseline, rows: [row(88, rx: 7_500, tx: 30)], since: 1, takenAt: 20)
        #expect(second.map(\.delta.rxBytes) == [2_500] && second.first?.delta.txBytes == 30)
        #expect(second.first?.processName == "daemon88" && second.first?.interfaceName == "en0")
    }

    @Test func aRowNewSinceTheLastAnswerCountsInFullAnOlderUnseenOneDoesNot() {
        let (_, baseline) = HelperNetworkSource.deltas(previous: nil, rows: [row(88, rx: 1)], since: 1, takenAt: 10)
        let (out, _) = HelperNetworkSource.deltas(previous: baseline, rows: [row(88, rx: 1), row(90, rx: 400, since: 15), row(91, rx: 900, since: 5)],
                                                  since: 1, takenAt: 20)
        // 90 started after the last answer; 91 had been counted already but was beyond the cap then.
        #expect(out.map(\.pid) == [90] && out.first?.delta.rxBytes == 400)
    }

    @Test func aRestartedHelperSetsANewBaseline() {
        let (_, baseline) = HelperNetworkSource.deltas(previous: nil, rows: [row(88, rx: 9_000)], since: 1, takenAt: 10)
        let (out, next) = HelperNetworkSource.deltas(previous: baseline, rows: [row(88, rx: 100, since: 50)], since: 50, takenAt: 60)
        #expect(out.isEmpty && next.since == 50)
    }

    @Test func rowsTheHelperDroppedAreForgotten() {
        let (_, baseline) = HelperNetworkSource.deltas(previous: nil, rows: [row(88, rx: 1), row(89, rx: 1)], since: 1, takenAt: 10)
        let (_, next) = HelperNetworkSource.deltas(previous: baseline, rows: [row(88, rx: 1)], since: 1,
                                                   takenAt: 10 + HelperNetworkSource.forgetAfterMicroseconds + 1)
        #expect(next.totals.count == 1)
    }

    @Test func aMissingOrOlderHelperGivesNothingAndIsAskedAgainLater() {
        let asked = Mutex(0)
        let clock = Mutex(Date(timeIntervalSince1970: 0))
        let source = HelperNetworkSource(uid: 501, now: { clock.withLock { $0 } }, fetch: { request in
            asked.withLock { $0 += 1 }
            #expect(request.operation == .otherNetwork && request.callerUID == 501)
            return HelperResponse(version: 2, id: request.id, error: "refused: protocol 3 is not 2")
        })
        #expect(source.poll().isEmpty)
        #expect(source.poll().isEmpty)
        #expect(asked.withLock { $0 } == 1)
        clock.withLock { $0 = $0.addingTimeInterval(HelperNetworkSource.retryInterval + 1) }
        _ = source.poll()
        #expect(asked.withLock { $0 } == 2)
    }

    @Test func answersBecomeWindowDeltas() {
        let totals = Mutex<UInt64>(1_000)
        let source = HelperNetworkSource(uid: 501, fetch: { request in
            let rx = totals.withLock { t -> UInt64 in defer { t += 3_000 }; return t }
            return HelperResponse(id: request.id, helperVersion: "2", takenAtMicroseconds: rx, network: [row(88, rx: rx)],
                                  networkSinceMicroseconds: 1)
        })
        #expect(source.poll().isEmpty)
        #expect(source.poll().map(\.delta.rxBytes) == [3_000])
    }

    @Test func otherAccountsBytesShrinkTheRemainder() async throws {
        let flows = ScriptedFlowSource()
        let others = ScriptedOthers()
        let interfaces = ScriptedInterfaces()
        let clock = StepClock()
        let owners = FixedOwners(table: [100: owner("com.example.browser", "Browser"), 300: owner("windowserver", "WindowServer", kind: .process)])
        let monitor = NetworkMonitor(flows: flows, otherAccounts: others, interfaces: interfaces, owners: owners, clock: clock,
                                     loadHostsFile: false)
        let browser = meta(pid: 100, name: "Browser", remote: "203.0.113.5")
        flows.push([obs(1, browser, rx: 1_000, tx: 100)])
        others.push([])
        interfaces.push([("en0", .physical, 10_000, 5_000)])
        _ = await monitor.sample()

        clock.advance(2)
        flows.push([obs(1, browser, rx: 51_000, tx: 2_100)])
        others.push([OtherAccountTraffic(pid: 300, uniqueProcessID: 3, processName: "WindowServer", interfaceName: "en0", medium: nil,
                                         transport: .tcp, delta: FlowCounters(rxBytes: 2_000, txBytes: 400))])
        interfaces.push([("en0", .physical, 63_000, 7_500)])
        let s = await monitor.sample()
        let en0 = try #require(s.reconciliation.first { $0.interface == "en0" })
        // Without the helper the remainder would be 3,000 received; its 2,000 come off it.
        #expect(en0.attributedRx == 52_000 && en0.remainderRx == 1_000 && en0.attributedTx == 2_400)
        let apps = try #require(s.apps.value)
        let server = try #require(apps.first { $0.app.name == "WindowServer" })
        #expect(server.amount.rxBytes == 2_000 && server.sites.map(\.item) == [.otherAccount])
        // They are not connections: the helper sends no endpoints.
        #expect(s.connections.value?.count == 1)
    }
}
