import Foundation
import Synchronization

/// Raw readings from one Mac, captured by `sightglass capture` and replayed by the tests (PRD 9:
/// "the test suite replays recorded fixtures per chip family"). Two reads of the CPU, memory,
/// network and process sources, the measured time between them, and what the engine computed
/// from exactly these reads. Every process name, path and folder is anonymized before it is
/// written, so a fixture can be shared publicly.
public struct Fixture: Codable, Sendable {
    public static let currentVersion = 1

    public struct Read: Codable, Sendable {
        public var cpu: [CoreTicks]
        public var loadAverage: [Double]
        public var memory: MemoryCounters
        public var interfaces: [InterfaceCounters]
        public var processes: ProcessSweep
    }

    public var version: Int
    public var capturedAt: Date
    public var machine: MachineInfo
    public var coreKinds: [CoreKind]
    /// Monotonic seconds between the two reads.
    public var elapsedSeconds: Double
    public var reads: [Read]
    /// The engine's snapshot from these reads when they were captured.
    public var expected: Snapshot?
}

// MARK: Capture

public enum FixtureCapture {
    /// Reads every replayed source twice, `interval` seconds apart, anonymizes the reads and
    /// records the engine's result for them.
    public static func capture(interval: Double, now: Date = Date()) async throws -> Fixture {
        let cpu = SystemCPUSource(), memory = SystemMemorySource(), network = SystemNetworkSource(), processes = SystemProcessSource()
        func read() throws -> Fixture.Read {
            Fixture.Read(cpu: try cpu.readCoreTicks(), loadAverage: cpu.loadAverage(), memory: try memory.readMemory(),
                         interfaces: try network.readInterfaces(), processes: processes.sweep(includeThreads: true))
        }
        let start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        let first = try read()
        try await Task.sleep(for: .seconds(interval))
        let end = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        let second = try read()
        var anonymizer = FixtureAnonymizer()
        var fixture = Fixture(version: Fixture.currentVersion, capturedAt: now, machine: MachineInfo.current(), coreKinds: cpu.coreKinds,
                              elapsedSeconds: Double(end - start) / 1e9,
                              reads: [anonymizer.anonymize(first), anonymizer.anonymize(second)], expected: nil)
        fixture.expected = await FixtureReplay.snapshot(fixture)
        return fixture
    }
}

/// Replaces every name, path and folder with stable tokens ("c12"), keeping the structure the
/// owner classifier reads: bundle extensions (".app", ".framework", ".xpc"), the folders that
/// define a bundle's layout and the system locations. Arguments are dropped. The same input
/// always maps to the same token within one capture, so processes of one app stay one owner.
public struct FixtureAnonymizer {
    static let kept: Set<String> = ["", "Applications", "Contents", "MacOS", "Frameworks", "Resources", "Versions", "Helpers",
                                    "XPCServices", "PlugIns", "Library", "System", "usr", "bin", "sbin", "libexec", "private",
                                    "var", "opt", "homebrew", "local", "Users", "Cellar", "Current", "A"]
    static let bundleExtensions: Set<String> = ["app", "appex", "framework", "xpc", "bundle", "plugin", "kext", "systemextension",
                                                "dylib", "xctoolchain", "platform", "docset"]
    private var tokens: [String: String] = [:]

    public init() {}

    mutating func token(_ component: String) -> String {
        if Self.kept.contains(component) { return component }
        // Only bundle extensions the classifier reads survive; anything else after a dot (a dotted
        // user or folder name) is part of the name and becomes the token too.
        let found = (component as NSString).pathExtension.lowercased()
        let ext = Self.bundleExtensions.contains(found) ? (component as NSString).pathExtension : ""
        let base = ext.isEmpty ? component : String(component.dropLast(ext.count + 1))
        let token: String
        if let known = tokens[base] { token = known } else { token = "c\(tokens.count + 1)"; tokens[base] = token }
        return ext.isEmpty ? token : "\(token).\(ext)"
    }

    mutating func path(_ path: String?) -> String? {
        path.map { $0.split(separator: "/", omittingEmptySubsequences: false).map { token(String($0)) }.joined(separator: "/") }
    }

    public mutating func anonymize(_ read: Fixture.Read) -> Fixture.Read {
        var read = read
        read.processes.processes = read.processes.processes.map { p in
            var p = p
            p.name = token(p.name)
            p.executablePath = path(p.executablePath)
            p.workingDirectory = path(p.workingDirectory)
            p.arguments = nil
            return p
        }
        return read
    }
}

// MARK: Replay

public enum FixtureReplay {
    /// The engine's snapshot for a fixture's two reads: the same sampler code the app runs, fed
    /// the recorded counters on a clock that advances by the recorded time.
    public static func snapshot(_ fixture: Fixture) async -> Snapshot? {
        guard fixture.reads.count >= 2 else { return nil }
        let index = ReplayIndex()
        let reads = fixture.reads
        var sources = EngineSources(machine: fixture.machine)
        sources.cpu = ReplayCPU(reads: reads, index: index, kinds: fixture.coreKinds)
        sources.memory = ReplayMemory(reads: reads, index: index)
        sources.network = ReplayNetwork(reads: reads, index: index)
        sources.processes = ReplayProcesses(reads: reads, index: index)
        sources.files = NoFiles()
        let clock = ReplayClock()
        let sampler = Sampler(sources: sources, clock: clock)
        let feeds: Set<Feed> = [.cpu, .memory, .network, .processes]
        _ = await sampler.sampleOnce(feeds: feeds)
        index.set(1)
        clock.advance(fixture.elapsedSeconds)
        return await sampler.sampleOnce(feeds: feeds)
    }
}

/// Which of the two reads the replay sources return.
final class ReplayIndex: Sendable {
    private let box = Mutex(0)
    var value: Int { box.withLock { $0 } }
    func set(_ i: Int) { box.withLock { $0 = i } }
}

final class ReplayClock: EngineClock {
    private let time = Mutex<UInt64>(1_000_000_000_000)
    func now() -> MonotonicTime { MonotonicTime(nanoseconds: time.withLock { $0 }) }
    func advance(_ seconds: Double) { time.withLock { $0 += UInt64((seconds * 1e9).rounded()) } }
}

struct ReplayCPU: CPUSource {
    let reads: [Fixture.Read]
    let index: ReplayIndex
    let kinds: [CoreKind]
    var coreKinds: [CoreKind] { kinds }
    func readCoreTicks() throws -> [CoreTicks] { reads[index.value].cpu }
    func loadAverage() -> [Double] { reads[index.value].loadAverage }
}

struct ReplayMemory: MemorySource {
    let reads: [Fixture.Read]
    let index: ReplayIndex
    func readMemory() throws -> MemoryCounters { reads[index.value].memory }
}

struct ReplayNetwork: NetworkSource {
    let reads: [Fixture.Read]
    let index: ReplayIndex
    func readInterfaces() throws -> [InterfaceCounters] { reads[index.value].interfaces }
}

struct ReplayProcesses: ProcessSource {
    let reads: [Fixture.Read]
    let index: ReplayIndex
    func sweep(includeThreads: Bool) -> ProcessSweep { reads[index.value].processes }
    func counters(for pid: Int32) -> ProcessCounters? { reads[index.value].processes.processes.first { $0.pid == pid } }
}

/// How fixtures are written and read: sorted keys, so a captured file diffs cleanly.
public enum FixtureCodec {
    public static func encode(_ fixture: Fixture) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(fixture)
    }

    public static func decode(_ data: Data) throws -> Fixture {
        try JSONDecoder().decode(Fixture.self, from: data)
    }
}

/// A disk with nothing on it: replays never look at the Mac they run on.
struct NoFiles: FileProbing {
    func kind(atPath path: String) -> FileKind? { nil }
    func text(atPath path: String) -> String? { nil }
}
