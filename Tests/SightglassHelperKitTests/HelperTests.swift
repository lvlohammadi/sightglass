import Darwin
import Foundation
import SightglassEngine
@testable import SightglassHelperKit
import Synchronization
import Testing

@Suite struct HelperProtocolTests {
    private func line(_ json: String) -> Data { Data(json.utf8) }

    @Test func aValidRequestRoundTrips() throws {
        let request = HelperRequest(id: 7, operation: .otherProcesses, callerUID: 501)
        var data = try HelperCodec.encode(request)
        #expect(data.last == 0x0A)
        data.removeLast()
        #expect(try HelperCodec.request(from: data, peerUID: 501) == request)
    }

    @Test func responsesRoundTrip() throws {
        let process = HelperProcess(pid: 400, parentPid: 1, uid: 88, startMicroseconds: 1, name: "WindowServer",
                                    path: "/System/Library/PrivateFrameworks/SkyLight.framework/Resources/WindowServer",
                                    cpuTimeNanoseconds: 9, footprintBytes: 10, diskBytesRead: 0, diskBytesWritten: 0,
                                    energyNanojoules: 3, wakeups: 2, threadCount: 12)
        let response = HelperResponse(id: 7, helperVersion: "1", processes: [process], takenAtMicroseconds: 5)
        var data = try HelperCodec.encode(response)
        data.removeLast()
        #expect(try HelperCodec.response(from: data) == response)
    }

    @Test func anOperationOutsideTheListIsRefused() {
        #expect(throws: HelperCodec.Refusal.unreadable) {
            try HelperCodec.request(from: line(#"{"version":3,"id":1,"operation":"run","callerUID":501}"#), peerUID: 501)
        }
        #expect(throws: HelperCodec.Refusal.unreadable) { try HelperCodec.request(from: line("not json"), peerUID: 501) }
    }

    @Test func anotherProtocolVersionIsRefused() {
        #expect(throws: HelperCodec.Refusal.wrongVersion(1)) {
            try HelperCodec.request(from: line(#"{"version":1,"id":1,"operation":"hello"}"#), peerUID: 501)
        }
    }

    @Test func aCallerCannotAskAsAnotherUser() {
        #expect(throws: HelperCodec.Refusal.wrongCaller) {
            try HelperCodec.request(from: line(#"{"version":3,"id":1,"operation":"otherProcesses","callerUID":0}"#), peerUID: 501)
        }
        #expect(throws: HelperCodec.Refusal.wrongCaller) {
            try HelperCodec.request(from: line(#"{"version":3,"id":1,"operation":"otherListeningPorts"}"#), peerUID: 501)
        }
    }

    @Test func anOversizedRequestIsRefusedUnread() {
        let big = Data(repeating: 0x20, count: HelperProtocol.maxRequestBytes + 1)
        #expect(throws: HelperCodec.Refusal.tooLong) { try HelperCodec.request(from: big, peerUID: 501) }
    }

    @Test func callerPolicy() {
        let policy = CallerPolicy(allowedUID: 501)
        #expect(policy.check(peerUID: 501, signingIdentifier: "io.github.lvlohammadi.sightglass") == .allowed)
        #expect(policy.check(peerUID: 501, signingIdentifier: "io.github.lvlohammadi.sightglass.cli") == .allowed)
        #expect(policy.check(peerUID: 502, signingIdentifier: "io.github.lvlohammadi.sightglass") != .allowed)
        #expect(policy.check(peerUID: 501, signingIdentifier: nil) != .allowed)
        #expect(policy.check(peerUID: 501, signingIdentifier: "com.example.other") != .allowed)
    }

    @Test func helloAnswersTheVersionAndNothingElse() {
        let response = HelperProcessReader.answer(HelperRequest(id: 3, operation: .hello), helperVersion: "1") { _ in
            Issue.record("hello must not read processes"); return []
        }
        #expect(response.id == 3 && response.helperVersion == "1" && response.processes == nil && response.error == nil)
    }

    /// Unprivileged, the reader returns the processes this user can read that another uid
    /// owns: none of them is ours.
    @Test func readerLeavesOutTheCallersOwnProcesses() {
        let mine = getuid()
        let others = HelperProcessReader.otherProcesses(excludingUID: mine)
        #expect(others.allSatisfy { $0.uid != mine })
        let all = HelperProcessReader.otherProcesses(excludingUID: UInt32.max)
        #expect(all.contains { $0.pid == getpid() && $0.cpuTimeNanoseconds > 0 })
    }
}

/// The server and the client over a real socket in a temporary folder, in this process.
@Suite(.serialized) struct HelperSocketTests {
    private func socketPath() -> String {
        // sun_path is short: keep the path under /tmp.
        "/tmp/sg-\(UUID().uuidString.prefix(8)).sock"
    }

    private func start(policy: CallerPolicy, identifier: String?, reader: @escaping @Sendable (uid_t) -> [HelperProcess]) throws -> (String, Int32) {
        let path = socketPath()
        let listener = try HelperSocket.listen(path: path, ownerUID: nil)
        let server = HelperServer(policy: policy, signingIdentifier: { _ in identifier }) { request, _ in
            HelperProcessReader.answer(request, helperVersion: "test", read: reader)
        }
        Thread { server.run(listener: listener) }.start()
        return (path, listener)
    }

    /// Removes the socket's path so nothing can connect again. The listener is left open on
    /// purpose: its server thread is still blocked in accept(), and closing the descriptor let a
    /// test running in parallel get the same number, whose connections the old server then
    /// answered with the wrong policy (seen on a 3-core CI runner). A few descriptors per run.
    private func stop(_ path: String, _ listener: Int32) {
        unlink(path)
    }

    @Test func socketIsOnlyForItsOwner() throws {
        let (path, listener) = try start(policy: CallerPolicy(allowedUID: getuid()), identifier: nil) { _ in [] }
        defer { stop(path, listener) }
        var info = stat()
        #expect(stat(path, &info) == 0)
        #expect(info.st_mode & 0o777 == 0o600)
    }

    @Test func anAllowedCallerGetsTheProcesses() throws {
        let sample = HelperProcess(pid: 99_999, parentPid: 1, uid: 0, startMicroseconds: 1, name: "kernel_task", path: nil,
                                   cpuTimeNanoseconds: 5_000, footprintBytes: 1, diskBytesRead: 0, diskBytesWritten: 0,
                                   energyNanojoules: 0, wakeups: 0, threadCount: 400)
        let (path, listener) = try start(policy: CallerPolicy(allowedUID: getuid()), identifier: "io.github.lvlohammadi.sightglass") { _ in [sample] }
        defer { stop(path, listener) }
        let hello = HelperClient.send(HelperRequest(id: 1, operation: .hello), path: path)
        #expect(hello?.helperVersion == "test")
        let answer = HelperClient.send(HelperRequest(id: 2, operation: .otherProcesses, callerUID: getuid()), path: path)
        #expect(answer?.id == 2)
        #expect(answer?.processes == [sample])
    }

    @Test func anUnsignedOrForeignCallerIsRefused() throws {
        let (path, listener) = try start(policy: CallerPolicy(allowedUID: getuid()), identifier: "com.example.other") { _ in
            Issue.record("a refused caller must not cause a read"); return []
        }
        defer { stop(path, listener) }
        let answer = HelperClient.send(HelperRequest(id: 2, operation: .otherProcesses, callerUID: getuid()), path: path)
        #expect(answer?.error?.hasPrefix("refused") == true)
        #expect(answer?.processes == nil)
    }

    @Test func anotherUsersConnectionIsRefused() throws {
        let (path, listener) = try start(policy: CallerPolicy(allowedUID: getuid() &+ 1), identifier: "io.github.lvlohammadi.sightglass") { _ in [] }
        defer { stop(path, listener) }
        let answer = HelperClient.send(HelperRequest(id: 1, operation: .hello), path: path)
        #expect(answer?.error?.contains("not the installing user") == true)
    }

    /// The real code-signing check: the identifier read from the connection's audit token is
    /// this test process's own (the test bundle is signed ad hoc by the linker).
    @Test func theCallersSigningIdentifierComesFromItsAuditToken() throws {
        let seen = Mutex<String?>(nil)
        let path = socketPath()
        let listener = try HelperSocket.listen(path: path, ownerUID: nil)
        let server = HelperServer(policy: CallerPolicy(allowedUID: getuid(), identifiers: []), signingIdentifier: { token in
            let id = CodeIdentity.signingIdentifier(token)
            seen.withLock { $0 = id }
            return id
        }) { request, _ in HelperResponse(id: request.id) }
        Thread { server.run(listener: listener) }.start()
        defer { stop(path, listener) }
        let answer = HelperClient.send(HelperRequest(id: 1, operation: .hello), path: path)
        let own = try #require(CodeIdentity.ownIdentifier())
        #expect(seen.withLock { $0 } == own)
        #expect(answer?.error?.contains("is not Sightglass") == true)
    }

    /// The helper must outlive a connection that went away and a full descriptor table; only a
    /// closed listener ends it.
    @Test func onlyAClosedListenerEndsTheServer() {
        #expect(HelperServer.acceptFailureIsFinal(EBADF))
        #expect(HelperServer.acceptFailureIsFinal(EINVAL))
        #expect(HelperServer.acceptFailureIsFinal(ENOTSOCK))
        for code in [EMFILE, ENFILE, ECONNABORTED, ENOBUFS, ENOMEM] {
            #expect(!HelperServer.acceptFailureIsFinal(code))
        }
    }

    @Test func noSocketMeansNoHelper() {
        #expect(HelperClient.send(HelperRequest(id: 1, operation: .hello), path: "/tmp/sg-missing-\(UUID().uuidString.prefix(6)).sock") == nil)
    }
}

/// The engine side: merge when the helper answers, the plain sweep when it does not.
@Suite struct HelperProcessSourceTests {
    struct FixedSource: ProcessSource {
        var sweepValue: ProcessSweep
        func sweep(includeThreads: Bool) -> ProcessSweep { sweepValue }
        func counters(for pid: Int32) -> ProcessCounters? { nil }
    }

    static func mine(_ pid: Int32) -> ProcessCounters {
        ProcessCounters(pid: pid, parentPid: 1, responsiblePid: nil, uid: 501, startTimeMicroseconds: 1, name: "mine",
                        executablePath: nil, arguments: nil, workingDirectory: nil, cpuTimeNanoseconds: 1, footprintBytes: 1,
                        diskBytesRead: 0, diskBytesWritten: 0, energyNanojoules: 0, wakeups: 0, threadCount: 1)
    }

    static func other(_ pid: Int32, _ name: String) -> HelperProcess {
        HelperProcess(pid: pid, parentPid: 1, uid: 88, startMicroseconds: 2, name: name, path: "/x/\(name)",
                      cpuTimeNanoseconds: 7_000, footprintBytes: 300, diskBytesRead: 4, diskBytesWritten: 5,
                      energyNanojoules: 6, wakeups: 8, threadCount: 9)
    }

    let base = FixedSource(sweepValue: ProcessSweep(processes: [mine(10), mine(11)], totalCount: 5, unreadableCount: 3, takenAtMicroseconds: 9))

    @Test func helperProcessesJoinTheSweepAsMeasured() {
        let source = HelperProcessSource(base: base, uid: 501, fetch: { request in
            #expect(request.operation == .otherProcesses && request.callerUID == 501)
            return HelperResponse(id: request.id, processes: [Self.other(400, "WindowServer"), Self.other(0, "kernel_task"), Self.other(10, "dup")])
        })
        let sweep = source.sweep(includeThreads: false)
        #expect(sweep.processes.map(\.pid) == [10, 11, 400, 0])
        #expect(sweep.unreadableCount == 1)
        let window = sweep.processes.first { $0.pid == 400 }
        #expect(window?.name == "WindowServer" && window?.cpuTimeNanoseconds == 7_000 && window?.uid == 88)
        #expect(window?.arguments == nil && window?.workingDirectory == nil)
    }

    @Test func withoutTheHelperTheSweepIsUnchangedAndItIsNotAskedAgainAtOnce() {
        let asked = Mutex(0)
        let clock = Mutex(Date(timeIntervalSince1970: 0))
        let source = HelperProcessSource(base: base, uid: 501, now: { clock.withLock { $0 } }, fetch: { _ in
            asked.withLock { $0 += 1 }; return nil
        })
        #expect(source.sweep(includeThreads: false) == base.sweepValue)
        #expect(source.sweep(includeThreads: false) == base.sweepValue)
        #expect(asked.withLock { $0 } == 1)
        clock.withLock { $0 += 61 }
        _ = source.sweep(includeThreads: false)
        #expect(asked.withLock { $0 } == 2)
    }

    @Test func aRefusalOrAnotherVersionFallsBackToo() {
        for answer in [HelperResponse(id: 1, error: "refused: user 502"), HelperResponse(version: 1, id: 1, processes: [Self.other(400, "W")]),
                       HelperResponse(id: 99, processes: [Self.other(400, "W")])] {
            let source = HelperProcessSource(base: base, uid: 501, fetch: { _ in answer })
            #expect(source.sweep(includeThreads: false) == base.sweepValue)
        }
    }

    @Test func nothingUnreadableMeansNoQuestion() {
        let full = FixedSource(sweepValue: ProcessSweep(processes: [Self.mine(1)], totalCount: 1, unreadableCount: 0, takenAtMicroseconds: 1))
        let source = HelperProcessSource(base: full, uid: 501, fetch: { _ in Issue.record("asked with nothing to add"); return nil })
        _ = source.sweep(includeThreads: false)
    }

    @Test func statusReadsTheHelloAnswer() {
        #expect(HelperStatus.current(fetch: { _ in nil }, installed: false) == .notInstalled)
        #expect(HelperStatus.current(fetch: { _ in nil }, installed: true) == .notAnswering("No answer on its socket"))
        #expect(HelperStatus.current(fetch: { HelperResponse(id: $0.id, helperVersion: "1") }, installed: true) == .running(version: "1"))
        #expect(HelperStatus.current(fetch: { HelperResponse(version: 0, id: $0.id, helperVersion: "0") }, installed: true) == .outdated(helper: "0"))
    }
}


@Suite struct HelperProtocolTwoTests {
    func line(_ text: String) -> Data { Data(text.utf8) }

    @Test func listeningPortsAreAskedAndAnsweredWithinTheCap() throws {
        let request = try HelperCodec.request(from: line(#"{"version":3,"id":7,"operation":"otherListeningPorts","callerUID":501,"includeUDP":true}"#),
                                              peerUID: 501)
        #expect(request.operation == .otherListeningPorts && request.includeUDP == true)
        let many = (0..<(HelperProtocol.maxSockets + 10)).map { HelperListeningSocket(port: 80, proto: "tcp", address: "*", pid: Int32($0), name: "d") }
        var asked: (uid_t, Bool)?
        let answer = HelperProcessReader.answer(request, helperVersion: "2", readPorts: { asked = ($0, $1); return many })
        #expect(asked?.0 == 501 && asked?.1 == true)
        #expect(answer.sockets?.count == HelperProtocol.maxSockets && answer.processes == nil)
        // The answer survives the wire.
        let decoded = try HelperCodec.response(from: HelperCodec.encode(answer))
        #expect(decoded.sockets?.first == many.first)
    }

    @Test func versionOneProcessesDecodeWithoutAWorkingDirectory() throws {
        let p = HelperProcess(pid: 5, parentPid: 1, uid: 0, startMicroseconds: 1, name: "d", path: nil, cpuTimeNanoseconds: 1,
                              footprintBytes: 1, diskBytesRead: 0, diskBytesWritten: 0, energyNanojoules: 0, wakeups: 0, threadCount: 1,
                              workingDirectory: "/srv")
        var object = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(p)) as? [String: Any])
        #expect(object["workingDirectory"] as? String == "/srv")
        object["workingDirectory"] = nil
        let old = try JSONDecoder().decode(HelperProcess.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(old.workingDirectory == nil && old.pid == 5)
    }
}
