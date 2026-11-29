import Darwin
import Foundation
import Synchronization
import SightglassEngine
import Testing
@testable import SightglassAI

extension Tag {
    /// Reads this Mac's real files and processes. Skipped unless `SIGHTGLASS_LIVE=1`.
    @Tag static var live: Self
}

/// True when live checks against this Mac were asked for.
let liveEnabled = ProcessInfo.processInfo.environment["SIGHTGLASS_LIVE"] == "1"

struct TestError: Error, CustomStringConvertible {
    var description: String
    init(_ d: String) { description = d }
}

enum Fixture {
    static func url(_ name: String) throws -> URL {
        try #require(Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures"))
    }

    static func data(_ name: String) throws -> Data { try Data(contentsOf: url(name)) }

    static func text(_ name: String) throws -> String { String(decoding: try data(name), as: UTF8.self) }
}

/// Fixed instants. `utc("2026-11-28T22:00:00Z")`.
func utc(_ text: String) -> Date {
    guard let d = AITime.parseISO8601(text) else { fatalError("bad test date \(text)") }
    return d
}

func zone(_ id: String) -> TimeZone {
    guard let z = TimeZone(identifier: id) else { fatalError("no zone \(id)") }
    return z
}

/// A clock standing still at a settable instant.
final class TestClock: AIClock, EngineClock, Sendable {
    private let state: Mutex<Date>
    init(_ date: Date) { state = Mutex(date) }
    func now() -> Date { state.withLock { $0 } }
    func now() -> MonotonicTime { MonotonicTime(nanoseconds: UInt64(state.withLock { $0.timeIntervalSince1970 } * 1e9)) }
    func set(_ date: Date) { state.withLock { $0 = date } }
    func advance(_ seconds: Double) { state.withLock { $0 = $0.addingTimeInterval(seconds) } }
}

/// A fresh folder standing in for a home folder; removed by `cleanup()`.
struct TempHome {
    let path: String

    init() throws {
        var template = Array((NSTemporaryDirectory() + "sgai-XXXXXX").utf8CString)
        guard let made = mkdtemp(&template) else { throw TestError("mkdtemp failed") }
        path = String(cString: made)
    }

    func cleanup() { try? FileManager.default.removeItem(atPath: path) }

    @discardableResult
    func write(_ relative: String, _ text: String) throws -> String {
        let full = path + "/" + relative
        try FileManager.default.createDirectory(atPath: (full as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: URL(fileURLWithPath: full))
        return full
    }

    func append(_ relative: String, _ text: String) throws {
        let handle = try FileHandle(forWritingTo: URL(fileURLWithPath: path + "/" + relative))
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
        try handle.close()
    }

    func copy(fixture: String, to relative: String) throws {
        try write(relative, Fixture.text(fixture))
    }
}

/// An HTTP client that answers from a table and records what was asked.
final class FakeHTTP: HTTPClient, Sendable {
    struct Route: Sendable {
        var status: Int
        var body: Data
        var error: String?
        var delay: Double = 0
    }
    private let state = Mutex<(routes: [String: Route], log: [String])>(([:], []))

    /// `key` is "host:port/path" ("127.0.0.1:11434/api/ps").
    func set(_ key: String, status: Int = 200, body: Data) { state.withLock { $0.routes[key] = Route(status: status, body: body) } }
    func fail(_ key: String, _ message: String) { state.withLock { $0.routes[key] = Route(status: 0, body: Data(), error: message) } }
    func slow(_ key: String, delay: Double, body: Data) { state.withLock { $0.routes[key] = Route(status: 200, body: body, delay: delay) } }
    var log: [String] { state.withLock { $0.log } }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        let key = "\(request.url.host ?? ""):\(request.url.port ?? 0)\(request.url.path)"
        let route = state.withLock { s -> Route? in
            s.log.append(key)
            return s.routes[key]
        }
        guard let route else { throw HTTPClientError("Nothing is listening") }
        if route.delay > 0 { try await Task.sleep(for: .seconds(route.delay)) }
        if let error = route.error { throw HTTPClientError(error) }
        return HTTPResponse(status: route.status, body: route.body)
    }
}

/// A process table from a list.
final class FakeProcesses: ProcessSource, Sendable {
    let table: Mutex<[ProcessCounters]>
    init(_ processes: [ProcessCounters]) { table = Mutex(processes) }
    func set(_ processes: [ProcessCounters]) { table.withLock { $0 = processes } }
    func sweep(includeThreads: Bool) -> ProcessSweep {
        let list = table.withLock { $0 }
        return ProcessSweep(processes: list, totalCount: list.count, unreadableCount: 0, takenAtMicroseconds: 1_000_000)
    }
    func counters(for pid: Int32) -> ProcessCounters? { table.withLock { $0.first { $0.pid == pid } } }
}

func process(pid: Int32, path: String, cpuNs: UInt64 = 0, footprint: UInt64 = 0, energyNj: UInt64 = 0, parent: Int32 = 1) -> ProcessCounters {
    ProcessCounters(pid: pid, parentPid: parent, responsiblePid: pid, uid: 501, startTimeMicroseconds: 500_000,
                    name: String(path.split(separator: "/").last ?? ""), executablePath: path, arguments: [path], workingDirectory: nil,
                    cpuTimeNanoseconds: cpuNs, footprintBytes: footprint, diskBytesRead: 0, diskBytesWritten: 0,
                    energyNanojoules: energyNj, wakeups: 0, threadCount: 4)
}

struct FakePorts: PortSource {
    let ports: [ListeningPort]
    func listeningPorts(includeUDP: Bool) -> [ListeningPort] { ports }
}

struct FakeGPU: GPUSource {
    func readGPU() -> GPUVitals {
        var g = GPUVitals.unavailable("test")
        g.utilization = .measured(0.42)
        return g
    }
}

/// A tiny HTTP/1.1 server on 127.0.0.1 for the status client: real sockets, canned answers.
final class MockHTTPServer: Sendable {
    struct Route: Sendable {
        var status: Int
        var body: Data
        var delay: Double
    }

    let port: UInt16
    private let listener: Int32
    private let state = Mutex<(routes: [String: Route], hits: [String])>(([:], []))
    private let stopped = Atomic<Bool>(false)

    init() throws {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw TestError("socket failed") }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        addr.sin_port = 0
        let bound = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        guard bound == 0, listen(fd, 16) == 0 else { close(fd); throw TestError("bind or listen failed") }
        var out = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &out) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &len) } }
        port = UInt16(bigEndian: out.sin_port)
        listener = fd
        let thread = Thread { [self] in acceptLoop() }
        thread.start()
    }

    /// Stops accepting. The accept thread closes the socket itself, so its descriptor number cannot be
    /// reused by another test's server while this thread still waits on it.
    func stop() { stopped.store(true, ordering: .sequentiallyConsistent) }

    func route(_ path: String, status: Int = 200, body: Data, delay: Double = 0) {
        state.withLock { $0.routes[path] = Route(status: status, body: body, delay: delay) }
    }

    var hits: [String] { state.withLock { $0.hits } }

    func url(_ path: String) -> URL {
        guard let u = URL(string: "http://127.0.0.1:\(port)\(path)") else { fatalError("bad url") }
        return u
    }

    private func acceptLoop() {
        defer { close(listener) }
        while !stopped.load(ordering: .sequentiallyConsistent) {
            var p = pollfd(fd: listener, events: Int16(POLLIN), revents: 0)
            guard poll(&p, 1, 20) > 0 else { continue }
            let client = accept(listener, nil, nil)
            if client < 0 { continue }
            let thread = Thread { [self] in handle(client) }
            thread.start()
        }
    }

    private func handle(_ client: Int32) {
        defer { close(client) }
        var request = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while !request.contains(Data("\r\n\r\n".utf8)) {
            let n = read(client, &buffer, buffer.count)
            if n <= 0 { return }
            request.append(contentsOf: buffer[0..<n])
        }
        let line = String(decoding: request.prefix { $0 != 13 }, as: UTF8.self)
        let path = line.split(separator: " ").dropFirst().first.map(String.init) ?? "/"
        let route = state.withLock { s -> Route? in
            s.hits.append(path)
            return s.routes[path]
        }
        let r = route ?? Route(status: 404, body: Data("not found".utf8), delay: 0)
        if r.delay > 0 { Thread.sleep(forTimeInterval: r.delay) }
        var response = Data("HTTP/1.1 \(r.status) X\r\nContent-Type: application/json\r\nContent-Length: \(r.body.count)\r\nConnection: close\r\n\r\n".utf8)
        response.append(r.body)
        response.withUnsafeBytes { raw in
            var sent = 0
            while sent < raw.count {
                let n = write(client, raw.baseAddress! + sent, raw.count - sent)
                if n <= 0 { return }
                sent += n
            }
        }
    }
}
