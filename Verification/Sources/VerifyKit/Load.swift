import Darwin
import Foundation

/// Load made by this tool's own short-lived child processes, inside a temporary folder,
/// and removed afterwards. Every child also stops itself after `maxSeconds`, so nothing
/// outlives a crashed parent for long.
public final class LoadGenerator: @unchecked Sendable {
    public struct Plan: Sendable {
        public var cpuWorkers = 4
        /// Busy children at background priority, which macOS keeps on the efficiency cores: one per
        /// efficiency core. The cluster's frequency is compared with the cycles these children count,
        /// which is the same number only while they keep every core of the cluster busy. With one
        /// child on a busy Mac the cluster also ran other work, at other frequencies, while the child
        /// waited, and the comparison failed by 1–5% (17 of 23 rounds at 1.0.3).
        public var efficiencyWorkers = Plan.efficiencyCores
        static var efficiencyCores: Int {
            var n: Int32 = 0
            var size = MemoryLayout<Int32>.size
            return sysctlbyname("hw.perflevel1.logicalcpu", &n, &size, nil, 0) == 0 && n > 0 ? Int(n) : 1
        }
        public var memoryMiB = 1024
        public var diskMiBPerSecond = 40
        public var loopbackMiBPerSecond = 50
        public var maxSeconds = 1_800
        public init() {}
    }

    private var children: [Process] = []
    public private(set) var cpuPids: [Int32] = []
    public private(set) var efficiencyPids: [Int32] = []
    public private(set) var memoryPid: Int32?
    public private(set) var loopbackPid: Int32?
    public private(set) var loopbackPort: Int?
    public let folder: URL
    private let executable: String

    public init(executable: String) throws {
        self.executable = executable
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("sightglass-verify-\(getpid())-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func spawn(_ arguments: [String], output: Pipe? = nil) throws -> Process {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: executable)
        p.arguments = arguments
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = output ?? FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
        children.append(p)
        return p
    }

    /// Every child is still running.
    public var allRunning: Bool { !children.isEmpty && children.allSatisfy(\.isRunning) }

    public func start(_ plan: Plan) throws {
        let limit = String(plan.maxSeconds)
        for _ in 0..<plan.cpuWorkers { cpuPids.append(try spawn(["_burn", limit]).processIdentifier) }
        for _ in 0..<plan.efficiencyWorkers { efficiencyPids.append(try spawn(["_burn-background", limit]).processIdentifier) }
        if plan.memoryMiB > 0 { memoryPid = try spawn(["_hold-memory", String(plan.memoryMiB), limit]).processIdentifier }
        if plan.diskMiBPerSecond > 0 { _ = try spawn(["_write-disk", folder.path, String(plan.diskMiBPerSecond), limit]) }
        if plan.loopbackMiBPerSecond > 0 {
            let pipe = Pipe()
            let p = try spawn(["_loopback", String(plan.loopbackMiBPerSecond), limit], output: pipe)
            loopbackPid = p.processIdentifier
            // The child prints the port it listens on.
            let line = pipe.fileHandleForReading.availableLine(timeout: 5)
            loopbackPort = line.flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        }
        // Let the memory child finish touching its pages and the rates settle.
        Thread.sleep(forTimeInterval: 3)
    }

    public func stop() {
        for p in children where p.isRunning { kill(p.processIdentifier, SIGKILL) }
        for p in children { p.waitUntilExit() }
        children.removeAll()
        try? FileManager.default.removeItem(at: folder)
    }

    deinit { stop() }
}

extension FileHandle {
    func availableLine(timeout: Double) -> String? {
        let deadline = Date().addingTimeInterval(timeout)
        var data = Data()
        let fd = fileDescriptor
        var byte: UInt8 = 0
        let flags = fcntl(fd, F_GETFL)
        _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        while Date() < deadline {
            let n = Darwin.read(fd, &byte, 1)
            if n == 1 {
                if byte == 10 { break }
                data.append(byte)
            } else {
                usleep(10_000)
            }
        }
        return data.isEmpty ? nil : String(decoding: data, as: UTF8.self)
    }
}

/// The bodies of the child processes. Each runs until killed or until its time limit.
public enum LoadChild {
    /// The same loop at Darwin background priority, so the scheduler runs it on efficiency cores.
    public static func burnInBackground(maxSeconds: Double) -> Never {
        _ = setpriority(PRIO_DARWIN_PROCESS, 0, PRIO_DARWIN_BG)
        burn(maxSeconds: maxSeconds)
    }

    public static func burn(maxSeconds: Double) -> Never {
        let end = Date().addingTimeInterval(maxSeconds)
        var x = 0.0
        while true {
            for _ in 0..<5_000_000 { x += 1.000001 }
            if Date() > end || getppid() == 1 { exit(x > 0 ? 0 : 1) }
        }
    }

    /// Allocates and keeps resident `mib` MiB of incompressible data.
    public static func holdMemory(mib: Int, maxSeconds: Double) -> Never {
        let size = mib << 20
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 16_384)
        arc4random_buf(buffer, size)
        let end = Date().addingTimeInterval(maxSeconds)
        let page = 16_384
        while Date() < end, getppid() != 1 {
            // Touch every page now and then so the pages stay resident and are not compressed away.
            var p = 0
            while p < size { buffer.storeBytes(of: buffer.load(fromByteOffset: p, as: UInt8.self) &+ 1, toByteOffset: p, as: UInt8.self); p += page }
            sleep(1)
        }
        exit(0)
    }

    /// Writes `mibPerSecond` MiB/s to files in `folder`, uncached, in 20 even slices a second so
    /// the rate is steady over any window, cycling over a few files so the folder stays small.
    public static func writeDisk(folder: String, mibPerSecond: Int, maxSeconds: Double) -> Never {
        let slice = max(1, mibPerSecond) << 20 / 20
        let data = UnsafeMutableRawPointer.allocate(byteCount: slice, alignment: 16_384)
        arc4random_buf(data, slice)
        let end = Date().addingTimeInterval(maxSeconds)
        var file = 0
        var fd: Int32 = -1
        var inFile = 0
        while Date() < end, getppid() != 1 {
            let started = Date()
            if fd < 0 || inFile >= 64 << 20 {
                if fd >= 0 { close(fd) }
                fd = open(folder + "/load-\(file % 4).bin", O_WRONLY | O_CREAT | O_TRUNC, 0o600)
                if fd < 0 { exit(2) }
                _ = fcntl(fd, F_NOCACHE, 1)
                file += 1; inFile = 0
            }
            let n = write(fd, data, slice)
            if n <= 0 { exit(2) }
            inFile += n
            _ = fsync(fd)
            let spent = Date().timeIntervalSince(started)
            if spent < 0.05 { usleep(useconds_t((0.05 - spent) * 1e6)) }
        }
        exit(0)
    }

    /// Sends `mibPerSecond` MiB/s from one socket to another over 127.0.0.1. Also listens on
    /// ::1 with the same port, the way dual-stack servers do. Prints the port on stdout.
    public static func loopback(mibPerSecond: Int, maxSeconds: Double) -> Never {
        let listener = socket(AF_INET, SOCK_STREAM, 0)
        var yes: Int32 = 1
        setsockopt(listener, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        addr.sin_port = 0
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        withUnsafeMutablePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { _ = bind(listener, $0, len) } }
        listen(listener, 4)
        withUnsafeMutablePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { _ = getsockname(listener, $0, &len) } }
        let port = UInt16(bigEndian: addr.sin_port)

        // A second listener on ::1, same port.
        let listener6 = socket(AF_INET6, SOCK_STREAM, 0)
        var addr6 = sockaddr_in6()
        addr6.sin6_family = sa_family_t(AF_INET6)
        addr6.sin6_addr = in6addr_loopback
        addr6.sin6_port = port.bigEndian
        withUnsafeMutablePointer(to: &addr6) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { _ = bind(listener6, $0, socklen_t(MemoryLayout<sockaddr_in6>.size)) } }
        listen(listener6, 4)

        print(port)
        fflush(stdout)

        let sender = socket(AF_INET, SOCK_STREAM, 0)
        let connected = withUnsafeMutablePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(sender, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        if connected != 0 { exit(3) }
        let receiver = accept(listener, nil, nil)
        let drain = Thread {
            let buffer = UnsafeMutableRawPointer.allocate(byteCount: 1 << 20, alignment: 16)
            while read(receiver, buffer, 1 << 20) > 0 {}
        }
        drain.start()

        let chunk = 256 << 10
        let data = UnsafeMutableRawPointer.allocate(byteCount: chunk, alignment: 16)
        memset(data, 0x5a, chunk)
        let perTick = max(1, mibPerSecond) << 20 / 20     // 20 ticks per second, for a steady rate
        let end = Date().addingTimeInterval(maxSeconds)
        while Date() < end, getppid() != 1 {
            let started = Date()
            var sent = 0
            while sent < perTick { let n = write(sender, data, min(chunk, perTick - sent)); if n <= 0 { exit(4) }; sent += n }
            let spent = Date().timeIntervalSince(started)
            if spent < 0.05 { usleep(useconds_t((0.05 - spent) * 1e6)) }
        }
        exit(0)
    }
}
