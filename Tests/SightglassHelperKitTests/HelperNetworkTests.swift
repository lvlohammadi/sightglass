import Foundation
import SightglassEngine
@testable import SightglassHelperKit
import Synchronization
import Testing

/// Polls in order, then repeats the last.
private final class ScriptedPolls: Sendable {
    private let queue: Mutex<[Result<[NetworkStatisticsFlow], NetworkStatisticsClient.Failure>]>
    init(_ polls: [Result<[NetworkStatisticsFlow], NetworkStatisticsClient.Failure>]) { queue = Mutex(polls) }
    func next() -> Result<[NetworkStatisticsFlow], NetworkStatisticsClient.Failure> {
        queue.withLock { q in q.count > 1 ? q.removeFirst() : (q.first ?? .success([])) }
    }
}

private func flow(_ id: UInt64, pid: Int32, rx: UInt64, tx: UInt64 = 0, interface: String? = "en0", closed: Bool = false,
                  provider: String = "tcp", name: String = "daemon") -> NetworkStatisticsFlow {
    NetworkStatisticsFlow(id: id, pid: pid, effectivePid: pid, processName: name, uniqueProcessID: UInt64(pid) * 10, provider: provider,
                          interfaceName: interface, rxBytes: rx, txBytes: tx, rxPackets: rx / 100, txPackets: tx / 100, isClosed: closed)
}

/// pid 501xx belong to the caller (uid 501); everything else to root.
private let uids: HelperNetworkAccount.OwnerUID = { pid in pid >= 50_100 && pid < 50_200 ? 501 : (pid == 999 ? nil : 0) }

@Suite struct HelperNetworkProtocolTests {
    func line(_ text: String) -> Data { Data(text.utf8) }

    @Test func otherNetworkIsAskedOnlyForTheConnectingUser() throws {
        let request = try HelperCodec.request(from: line(#"{"version":3,"id":4,"operation":"otherNetwork","callerUID":501}"#), peerUID: 501)
        #expect(request.operation == .otherNetwork && request.callerUID == 501)
        #expect(throws: HelperCodec.Refusal.wrongCaller) {
            try HelperCodec.request(from: line(#"{"version":3,"id":4,"operation":"otherNetwork"}"#), peerUID: 501)
        }
        #expect(throws: HelperCodec.Refusal.wrongCaller) {
            try HelperCodec.request(from: line(#"{"version":3,"id":4,"operation":"otherNetwork","callerUID":0}"#), peerUID: 501)
        }
        // A version 2 app cannot ask a version 3 helper, and the reverse.
        #expect(throws: HelperCodec.Refusal.wrongVersion(2)) {
            try HelperCodec.request(from: line(#"{"version":2,"id":4,"operation":"otherProcesses","callerUID":501}"#), peerUID: 501)
        }
        #expect(HelperProtocol.version == 3)
    }

    @Test func networkAnswersRoundTrip() throws {
        let row = HelperProcessNetwork(pid: 88, uniqueProcessID: 880, uid: 0, name: "mDNSResponder", interface: "en0", medium: "wifi",
                                       provider: "udp", rxBytes: 1_000, txBytes: 200, rxPackets: 10, txPackets: 2, sinceMicroseconds: 5)
        let response = HelperResponse(id: 4, helperVersion: "2", takenAtMicroseconds: 9, network: [row], networkSinceMicroseconds: 1)
        #expect(try HelperCodec.response(from: HelperCodec.encode(response)) == response)
        // A version 2 answer, without the new fields, still decodes.
        let old = try HelperCodec.response(from: line(#"{"version":2,"id":4,"helperVersion":"1"}"#))
        #expect(old.network == nil && old.networkSinceMicroseconds == nil)
    }

    @Test func aHelperWithoutCountingSaysSo() {
        let answer = HelperProcessReader.answer(HelperRequest(id: 2, operation: .otherNetwork, callerUID: 501), helperVersion: "2")
        #expect(answer.error != nil && answer.network == nil)
    }

    @Test func theAnswerCarriesRowsAndTheCountingStart() {
        let account = HelperNetworkAccount(poll: { .success([flow(1, pid: 88, rx: 500)]) }, ownerUID: uids, now: 7)
        let answer = HelperProcessReader.answer(HelperRequest(id: 2, operation: .otherNetwork, callerUID: 501), helperVersion: "2",
                                                network: account)
        #expect(answer.error == nil && answer.id == 2 && answer.networkSinceMicroseconds == 7)
        #expect(answer.network?.map(\.rxBytes) == [500] && answer.takenAtMicroseconds != nil)
    }

    @Test func aFailedPollIsAnErrorNotAnEmptyList() {
        let account = HelperNetworkAccount(poll: { .failure(.timedOut(seconds: 3)) }, ownerUID: uids)
        let answer = HelperProcessReader.answer(HelperRequest(id: 2, operation: .otherNetwork, callerUID: 501), helperVersion: "2",
                                                network: account)
        #expect(answer.error?.contains("timedOut") == true && answer.network == nil)
    }

    @Test func anOlderHelperIsReportedOutdated() {
        // A version 2 helper refuses a version 3 hello, with its own version on the refusal.
        let refusal = HelperResponse(version: 2, id: 0, error: "refused: protocol 3 is not 2")
        #expect(HelperStatus.current(fetch: { _ in refusal }, installed: true) == .outdated(helper: "protocol 2"))
    }
}

@Suite struct HelperNetworkAccountTests {
    @Test func growthIsAddedPerProcessAndInterface() throws {
        let polls = ScriptedPolls([
            .success([flow(1, pid: 88, rx: 1_000, tx: 100), flow(2, pid: 88, rx: 50, interface: "utun3")]),
            .success([flow(1, pid: 88, rx: 1_600, tx: 150), flow(2, pid: 88, rx: 80, interface: "utun3"), flow(3, pid: 88, rx: 10)]),
        ])
        let account = HelperNetworkAccount(poll: { polls.next() }, ownerUID: uids, now: 0)
        _ = account.read(excludingUID: 501, now: 1)
        let rows = try account.read(excludingUID: 501, now: 2).get()
        let en0 = try #require(rows.first { $0.interface == "en0" })
        #expect(en0.rxBytes == 1_610 && en0.txBytes == 150 && en0.uid == 0 && en0.sinceMicroseconds == 1)
        #expect(rows.first { $0.interface == "utun3" }?.rxBytes == 80)
    }

    @Test func aClosedFlowCountsOnceWithItsFinalCounters() throws {
        let polls = ScriptedPolls([
            .success([flow(1, pid: 88, rx: 100)]),
            .success([flow(1, pid: 88, rx: 300, closed: true), flow(2, pid: 88, rx: 40, closed: true)]),
            .success([]),
        ])
        let account = HelperNetworkAccount(poll: { polls.next() }, ownerUID: uids, now: 0)
        _ = account.read(excludingUID: 501, now: 1)
        #expect(try account.read(excludingUID: 501, now: 2).get().first?.rxBytes == 340)
        #expect(try account.read(excludingUID: 501, now: 3).get().first?.rxBytes == 340)
    }

    @Test func theCallersOwnProcessesAndUnknownAccountsAreLeftOut() throws {
        let account = HelperNetworkAccount(
            poll: { .success([flow(1, pid: 50_150, rx: 9_000), flow(2, pid: 88, rx: 10), flow(3, pid: 999, rx: 70_000)]) },
            ownerUID: uids, now: 0)
        let rows = try account.read(excludingUID: 501, now: 1).get()
        // The caller counts its own flows itself; a process whose account is unknown stays in the remainder.
        #expect(rows.map(\.pid) == [88])
    }

    @Test func theAnswerIsCappedBusiestFirst() throws {
        let count = HelperProtocol.maxNetworkEntries + 50
        let flows = (0..<count).map { flow(UInt64($0 + 1), pid: Int32(1_000 + $0), rx: UInt64($0 + 1)) }
        let account = HelperNetworkAccount(poll: { .success(flows) }, ownerUID: uids, now: 0)
        let rows = try account.read(excludingUID: 501, now: 1).get()
        #expect(rows.count == HelperProtocol.maxNetworkEntries)
        #expect(rows.first?.rxBytes == UInt64(count) && rows.last?.rxBytes == 51)
    }

    @Test func heldRowsAreBoundedAndExpire() throws {
        let polls = ScriptedPolls([.success((0..<10).map { flow(UInt64($0 + 1), pid: Int32(100 + $0), rx: 5, closed: true) }), .success([])])
        let account = HelperNetworkAccount(poll: { polls.next() }, ownerUID: uids, now: 0, retention: 10, maxRows: 4)
        #expect(try account.read(excludingUID: 501, now: 1).get().count == 4)
        #expect(try account.read(excludingUID: 501, now: 5_000_000).get().count == 4)
        #expect(try account.read(excludingUID: 501, now: 20_000_000).get().isEmpty)
    }

    @Test func aCounterThatWentBackStartsAgain() {
        #expect(HelperNetworkAccount.growth(500, 700) == 200)
        #expect(HelperNetworkAccount.growth(500, 30) == 30)
    }
}
