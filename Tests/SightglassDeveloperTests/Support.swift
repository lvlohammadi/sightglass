import Darwin
import Foundation
import Synchronization
import SightglassEngine
import Testing
@testable import SightglassDeveloper

extension Tag {
    /// Reads this Mac (git repositories, Docker, the process table). Skipped unless `SIGHTGLASS_LIVE=1`.
    @Tag static var live: Self
}

/// True when live checks against this Mac were asked for.
let liveEnabled = ProcessInfo.processInfo.environment["SIGHTGLASS_LIVE"] == "1"

enum Fixture {
    static func data(_ name: String) throws -> Data {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures"))
        return try Data(contentsOf: url)
    }

    static func decode<T: Decodable>(_ type: T.Type, _ name: String) throws -> T {
        try JSONDecoder().decode(T.self, from: data(name))
    }
}

/// A fresh folder under /tmp (short, so Unix socket paths fit), removed by `cleanup()`.
struct TempDir {
    let path: String

    init() throws {
        var template = Array("/tmp/sgdev-XXXXXX".utf8CString)
        guard let made = mkdtemp(&template) else { throw CommandError("mkdtemp failed") }
        path = String(cString: made)
    }

    func cleanup() { try? FileManager.default.removeItem(atPath: path) }

    func write(_ relative: String, _ text: String) throws {
        let full = path + "/" + relative
        try FileManager.default.createDirectory(atPath: (full as NSString).deletingLastPathComponent,
                                                withIntermediateDirectories: true)
        try Data(text.utf8).write(to: URL(fileURLWithPath: full))
    }
}

/// A scripted HTTP server on a Unix socket, standing in for a container runtime.
final class MockSocketServer: @unchecked Sendable {
    /// One part of a response, written after `delay`.
    struct Piece: Sendable {
        var bytes: Data
        var delay: TimeInterval = 0
    }

    /// How to answer a request.
    struct Reply: Sendable {
        var pieces: [Piece]
        /// Close without answering at all.
        var dropConnection = false

        static func json(_ body: Data, status: Int = 200) -> Reply {
            let head = "HTTP/1.1 \(status) \(status == 200 ? "OK" : "Error")\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\n\r\n"
            return Reply(pieces: [Piece(bytes: Data(head.utf8) + body)])
        }

        static func json(_ text: String, status: Int = 200) -> Reply { json(Data(text.utf8), status: status) }

        /// A chunked body, each chunk its own write with a pause between.
        static func chunked(_ chunks: [String], pause: TimeInterval = 0.01) -> Reply {
            var pieces = [Piece(bytes: Data("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nTransfer-Encoding: chunked\r\n\r\n".utf8))]
            for c in chunks {
                pieces.append(Piece(bytes: Data((String(c.utf8.count, radix: 16) + "\r\n" + c + "\r\n").utf8), delay: pause))
            }
            pieces.append(Piece(bytes: Data("0\r\n\r\n".utf8), delay: pause))
            return Reply(pieces: pieces)
        }
    }

    let path: String
    private let handler: @Sendable (String, String) -> Reply
    private let listener: Int32
    private let received = Mutex<[String]>([])
    private let stopped = Mutex(false)

    /// "METHOD /path" of every request seen, in order.
    var requests: [String] { received.withLock { $0 } }

    init(path: String, handler: @escaping @Sendable (_ method: String, _ path: String) -> Reply) throws {
        self.path = path
        self.handler = handler
        unlink(path)
        listener = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: bytes)
            raw[bytes.count] = 0
        }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listener, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard bound == 0, listen(listener, 16) == 0 else { throw CommandError("bind failed: \(errno)") }
        let thread = Thread { [self] in acceptLoop() }
        thread.start()
    }

    func stop() {
        stopped.withLock { $0 = true }
        shutdown(listener, SHUT_RDWR)
        close(listener)
        unlink(path)
    }

    private func acceptLoop() {
        while !stopped.withLock({ $0 }) {
            let fd = accept(listener, nil, nil)
            guard fd >= 0 else { if stopped.withLock({ $0 }) { return }; continue }
            var on: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
            let connection = Thread { [self] in serve(fd) }
            connection.start()
        }
    }

    private func serve(_ fd: Int32) {
        defer { close(fd) }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while data.firstRange(of: Data("\r\n\r\n".utf8)) == nil {
            let n = read(fd, &buffer, buffer.count)
            guard n > 0 else { return }
            data.append(contentsOf: buffer[0..<n])
        }
        let line = String(decoding: data.prefix(while: { $0 != 13 }), as: UTF8.self).split(separator: " ")
        guard line.count >= 2 else { return }
        let method = String(line[0]), target = String(line[1])
        received.withLock { $0.append("\(method) \(target)") }
        let reply = handler(method, target)
        if reply.dropConnection { return }
        for piece in reply.pieces {
            if piece.delay > 0 { Thread.sleep(forTimeInterval: piece.delay) }
            let ok = piece.bytes.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
            if ok < 0 { return }
        }
    }
}

/// A process source that hands out prepared sweeps (repeating the last) and counts calls.
final class FakeProcessSource: ProcessSource, @unchecked Sendable {
    private let sweeps: Mutex<[ProcessSweep]>
    private let count = Mutex(0)

    init(_ sweeps: [ProcessSweep]) { self.sweeps = Mutex(sweeps) }

    var calls: Int { count.withLock { $0 } }

    func sweep(includeThreads: Bool) -> ProcessSweep {
        count.withLock { $0 += 1 }
        return sweeps.withLock { list in
            if list.count > 1 { return list.removeFirst() }
            return list.first ?? ProcessSweep(processes: [], totalCount: 0, unreadableCount: 0, takenAtMicroseconds: 0)
        }
    }

    func counters(for pid: Int32) -> ProcessCounters? { nil }
}

/// No listening ports.
struct NoPorts: PortSource {
    func listeningPorts(includeUDP: Bool) -> [ListeningPort] { [] }
}

/// A command runner that answers from a table and records every call.
final class ScriptedRunner: CommandRunning, @unchecked Sendable {
    private let calls = Mutex<[[String]]>([])
    let answer: @Sendable ([String]) -> CommandResult

    init(answer: @escaping @Sendable ([String]) -> CommandResult) { self.answer = answer }

    var recorded: [[String]] { calls.withLock { $0 } }

    func run(_ executable: String, _ arguments: [String], environment: [String: String], directory: String?,
             timeout: Duration) throws -> CommandResult {
        calls.withLock { $0.append(arguments) }
        return answer(arguments)
    }
}

/// Builds a process for a sweep.
func process(_ pid: Int32, parent: Int32 = 1, name: String, path: String? = nil, args: [String]? = nil, cwd: String? = nil,
             cpuNs: UInt64 = 0, footprint: UInt64 = 0, energyNj: UInt64 = 0, start: UInt64 = 1_000_000) -> ProcessCounters {
    ProcessCounters(pid: pid, parentPid: parent, responsiblePid: nil, uid: 501, startTimeMicroseconds: start, name: name,
                    executablePath: path, arguments: args ?? [path ?? name], workingDirectory: cwd,
                    cpuTimeNanoseconds: cpuNs, footprintBytes: footprint, diskBytesRead: 0, diskBytesWritten: 0,
                    energyNanojoules: energyNj, wakeups: 0, threadCount: 1)
}

/// Runs a shell-free command and returns its stdout, for building test repositories.
@discardableResult
func sh(_ executable: String, _ args: [String], in dir: String? = nil) throws -> String {
    let r = try SystemCommandRunner().run(executable, args, environment: [
        "HOME": NSHomeDirectory(), "PATH": "/usr/bin:/bin", "GIT_AUTHOR_NAME": "Test", "GIT_AUTHOR_EMAIL": "test@example.invalid",
        "GIT_COMMITTER_NAME": "Test", "GIT_COMMITTER_EMAIL": "test@example.invalid", "GIT_CONFIG_NOSYSTEM": "1",
        "GIT_CONFIG_GLOBAL": "/dev/null", "LC_ALL": "C",
    ], directory: dir, timeout: .seconds(20))
    guard r.status == 0 else {
        throw CommandError("\(executable) \(args.joined(separator: " ")) failed: \(String(decoding: r.stderr, as: UTF8.self))")
    }
    return r.output
}
