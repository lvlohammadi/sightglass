import Foundation
import Synchronization

// The demo data set behind `--demo`: an invented Mac whose every reading is a smooth function
// of the demo clock's time. Rates come out of the engine's own calculators, so the sources only
// ever report cumulative counters, each the exact integral of the rate it is meant to show.
// No name here belongs to a real person, project, host or network.

// MARK: Clock

/// The demo engine's clock: a fixed origin, plus real elapsed time (when it follows real time),
/// plus whatever `advance(seconds:)` added. Advancing fills history quickly before the app starts.
public final class DemoClock: EngineClock, Sendable {
    /// Monotonic seconds at creation: about three days of uptime.
    public static let defaultOrigin: Double = 273_600

    private let origin: Double
    private let followsRealTime: Bool
    private let createdAt: UInt64
    private let offset = Mutex<Double>(0)

    /// - Parameter followsRealTime: false freezes the clock between `advance` calls (tests).
    public init(origin: Double = DemoClock.defaultOrigin, followsRealTime: Bool = true) {
        self.origin = origin
        self.followsRealTime = followsRealTime
        self.createdAt = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
    }

    /// Moves the clock forward without waiting.
    public func advance(seconds: Double) {
        offset.withLock { $0 += max(0, seconds) }
    }

    /// Monotonic seconds right now.
    public var seconds: Double {
        let real = followsRealTime ? Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) &- createdAt) / 1e9 : 0
        return origin + real + offset.withLock { $0 }
    }

    /// The clock's origin, the earliest time it reports.
    public var originSeconds: Double { origin }

    public func now() -> MonotonicTime {
        MonotonicTime(nanoseconds: UInt64(max(0, seconds) * 1e9))
    }
}

// MARK: Engine

public enum DemoEngine {
    /// An invented 14-inch MacBook Pro with an M3 Pro (5 performance + 6 efficiency cores, 18 GB).
    public static func machine(clock: DemoClock) -> MachineInfo {
        MachineInfo(modelIdentifier: "Mac15,6", modelName: "MacBook Pro", chip: "Apple M3 Pro", osVersion: "27.2",
                    memoryBytes: DemoWorld.memoryBytes, performanceCores: 5, efficiencyCores: 6,
                    bootTime: Date(timeIntervalSinceNow: -clock.seconds))
    }

    /// Every source the engine reads, on the demo data set.
    public static func sources(clock: DemoClock) -> EngineSources {
        let world = DemoWorld(clock: clock)
        var sources = EngineSources(machine: machine(clock: clock))
        sources.cpu = DemoCPUSource(world: world)
        sources.memory = DemoMemorySource(world: world)
        sources.network = DemoNetworkSource(world: world)
        sources.gpu = DemoGPUSource(world: world)
        sources.diskSpace = DemoDiskSpaceSource()
        sources.diskIO = DemoDiskIOSource(world: world)
        sources.battery = DemoBatterySource(world: world)
        sources.thermal = DemoThermalSource(world: world)
        sources.processes = DemoProcessSource(world: world)
        sources.tunnel = DemoTunnelSource()
        sources.clusterFrequency = DemoFrequencySource(world: world)
        sources.selfPid = DemoWorld.selfPid
        return sources
    }
}

extension Sampler {
    /// Samples every feed once, then once per demo second for `seconds` seconds, advancing the
    /// clock by one second before each read. The history rings and the owner baselines are full
    /// afterwards, so the first screen already has graphs and owner rows.
    public func prefill(seconds: Int, clock: DemoClock) {
        let feeds = Set(Feed.allCases)
        sampleOnce(feeds: feeds)
        for _ in 0..<max(0, seconds) {
            clock.advance(seconds: 1)
            sampleOnce(feeds: feeds)
        }
    }
}

// MARK: Signals

/// A rate that is a constant plus sine waves. Its integral is exact, so a counter built from it
/// gives back the rate the engine is meant to show. Monotonic while `base` ≥ the sum of amplitudes.
struct DemoSignal: Sendable {
    struct Term: Sendable {
        var amplitude: Double, period: Double, phase: Double
    }

    var base: Double
    var terms: [Term]

    init(_ base: Double, _ terms: [Term] = []) { self.base = base; self.terms = terms }

    /// A base with a slow wave and a faster ripple, `swing` at most (keep `swing` ≤ `base`).
    static func wave(_ base: Double, _ swing: Double, period: Double, phase: Double) -> DemoSignal {
        DemoSignal(base, [Term(amplitude: swing * 0.75, period: period, phase: phase),
                          Term(amplitude: swing * 0.25, period: period * 0.41, phase: phase * 1.7 + 1)])
    }

    static func constant(_ value: Double) -> DemoSignal { DemoSignal(value) }

    func rate(_ t: Double) -> Double {
        terms.reduce(base) { $0 + $1.amplitude * sin(2 * .pi * t / $1.period + $1.phase) }
    }

    /// Integral of the rate from 0 to `t`.
    func integral(_ t: Double) -> Double {
        terms.reduce(base * t) { sum, term in
            sum + term.amplitude * term.period / (2 * .pi) * (cos(term.phase) - cos(2 * .pi * t / term.period + term.phase))
        }
    }

    func integral(from start: Double, to end: Double) -> Double { max(0, integral(end) - integral(start)) }
}

private func bytes(_ value: Double) -> UInt64 { UInt64(max(0, value.rounded(.down))) }

// MARK: Processes

struct DemoProcess: Sendable {
    var pid: Int32
    var parentPid: Int32
    var responsiblePid: Int32?
    var name: String
    var path: String
    var arguments: [String]
    var workingDirectory: String
    /// Busy cores (share of one core).
    var cpu: DemoSignal
    var footprintMB: Double
    /// Bytes per second.
    var read: DemoSignal
    var write: DemoSignal
    /// Energy per busy core, in watts.
    var wattsPerCore: Double
    var wakeupsPerSecond: Double
    var threads: Int
    /// Seconds before the clock's origin that the process started.
    var startedBefore: Double

    init(_ pid: Int32, parent: Int32 = 1, responsible: Int32? = nil, _ name: String, _ path: String,
         args: [String]? = nil, cwd: String = "/", cpu: (Double, Double), memoryMB: Double,
         read: Double = 0, write: Double = 0, watts: Double = 2.0, wakeups: Double = 10, threads: Int,
         startedBefore: Double = 7_200) {
        let phase = Double(pid) * 0.618_034
        self.pid = pid; self.parentPid = parent; self.responsiblePid = responsible ?? pid
        self.name = name; self.path = path; self.arguments = args ?? [path]; self.workingDirectory = cwd
        self.cpu = .wave(cpu.0, min(cpu.1, cpu.0), period: 17 + Double(pid % 41), phase: phase)
        self.footprintMB = memoryMB
        self.read = .wave(read, read * 0.8, period: 23 + Double(pid % 29), phase: phase + 2)
        self.write = .wave(write, write * 0.8, period: 31 + Double(pid % 23), phase: phase + 4)
        self.wattsPerCore = watts; self.wakeupsPerSecond = wakeups; self.threads = threads
        self.startedBefore = startedBefore
    }
}

/// The shared state behind every demo source: the clock and the invented process table.
struct DemoWorld: Sendable {
    static let memoryBytes: UInt64 = 18 << 30
    static let selfPid: Int32 = 1_288
    static let coreKinds: [CoreKind] = Array(repeating: .performance, count: 5) + Array(repeating: .efficiency, count: 6)
    /// Wall-clock time at boot (clock time zero), in microseconds: November 2026.
    static let bootWallMicroseconds: UInt64 = 1_795_000_000_000_000
    /// Processes listed by the kernel that a user process cannot read (WindowServer, kernel_task, root daemons).
    static let unreadableCount = 152

    let clock: DemoClock
    let processes: [DemoProcess]
    let byPid: [Int32: Int]
    /// Busy cores in processes the sweep cannot read; part of the CPU total, in no row.
    let unreadable = DemoSignal.wave(0.55, 0.15, period: 43, phase: 0.9)

    init(clock: DemoClock) {
        self.clock = clock
        self.processes = Self.table
        self.byPid = Dictionary(uniqueKeysWithValues: Self.table.enumerated().map { ($0.element.pid, $0.offset) })
    }

    var t: Double { clock.seconds }
    var origin: Double { clock.originSeconds }

    /// Busy cores right now: every process plus the unreadable ones.
    func busyCores(_ t: Double) -> Double {
        processes.reduce(unreadable.rate(t)) { $0 + $1.cpu.rate(t) }
    }

    /// Integral of `busyCores` from 0 to `t`, in core-seconds.
    func busyIntegral(_ t: Double) -> Double {
        processes.reduce(unreadable.integral(t)) { $0 + $1.cpu.integral(t) }
    }

    func counters(_ p: DemoProcess, at t: Double) -> ProcessCounters {
        let start = origin - p.startedBefore
        let alive = max(0, t - start)
        let cpuNs = p.cpu.integral(from: start, to: t) * 1e9
        return ProcessCounters(
            pid: p.pid, parentPid: p.parentPid, responsiblePid: p.responsiblePid, uid: 501,
            startTimeMicroseconds: Self.bootWallMicroseconds + bytes(start * 1e6),
            name: p.name, executablePath: p.path, arguments: p.arguments, workingDirectory: p.workingDirectory,
            cpuTimeNanoseconds: bytes(cpuNs), footprintBytes: bytes(p.footprintMB * 1_048_576),
            diskBytesRead: bytes(p.read.integral(from: start, to: t)),
            diskBytesWritten: bytes(p.write.integral(from: start, to: t)),
            energyNanojoules: bytes(cpuNs * p.wattsPerCore), wakeups: bytes(p.wakeupsPerSecond * alive),
            threadCount: p.threads)
    }

    // The process table. Paths of Apple's apps are real, so their icons resolve; every project,
    // folder and model name is invented.
    private static let xcodeBin = "/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/"
    private static let webContent = "/System/Library/Frameworks/WebKit.framework/Versions/A/XPCServices/com.apple.WebKit.WebContent.xpc/Contents/MacOS/com.apple.WebKit.WebContent"
    private static let projects = "/Users/demo/Projects/"

    static let table: [DemoProcess] = {
        let day = 86_400.0
        var t: [DemoProcess] = []
        // Safari and its web content, GPU and networking helpers.
        t.append(DemoProcess(812, "Safari", "/Applications/Safari.app/Contents/MacOS/Safari",
                             cpu: (0.12, 0.05), memoryMB: 360, read: 40_000, write: 60_000, watts: 2.1, wakeups: 60, threads: 31, startedBefore: 5 * 3_600))
        for (i, load) in [(0.22, 0.12), (0.08, 0.04), (0.04, 0.02), (0.02, 0.01)].enumerated() {
            t.append(DemoProcess(Int32(901 + i), responsible: 812, "com.apple.WebKit.WebContent", webContent,
                                 cpu: load, memoryMB: [720, 450, 210, 120][i], read: 20_000, write: 8_000,
                                 watts: 2.2, wakeups: [180, 70, 30, 12][i], threads: [24, 19, 16, 14][i], startedBefore: 4 * 3_600 - Double(i) * 900))
        }
        t.append(DemoProcess(905, responsible: 812, "com.apple.WebKit.GPU",
                             "/System/Library/Frameworks/WebKit.framework/Versions/A/XPCServices/com.apple.WebKit.GPU.xpc/Contents/MacOS/com.apple.WebKit.GPU",
                             cpu: (0.09, 0.04), memoryMB: 300, watts: 2.4, wakeups: 120, threads: 12, startedBefore: 5 * 3_600))
        t.append(DemoProcess(906, responsible: 812, "com.apple.WebKit.Networking",
                             "/System/Library/Frameworks/WebKit.framework/Versions/A/XPCServices/com.apple.WebKit.Networking.xpc/Contents/MacOS/com.apple.WebKit.Networking",
                             cpu: (0.03, 0.01), memoryMB: 52, read: 10_000, write: 120_000, watts: 1.4, wakeups: 40, threads: 10, startedBefore: 5 * 3_600))

        // Xcode, its indexer and build service, and a build of an invented app.
        t.append(DemoProcess(1_020, "Xcode", "/Applications/Xcode.app/Contents/MacOS/Xcode",
                             cpu: (0.10, 0.03), memoryMB: 1_130, read: 90_000, write: 50_000, watts: 2.3, wakeups: 70, threads: 64, startedBefore: 3 * 3_600))
        t.append(DemoProcess(1_031, responsible: 1_020, "SourceKitService",
                             "/Applications/Xcode.app/Contents/SharedFrameworks/SourceKit.framework/Versions/A/XPCServices/SourceKitService.xpc/Contents/MacOS/SourceKitService",
                             cpu: (0.18, 0.08), memoryMB: 610, read: 300_000, write: 20_000, watts: 2.4, wakeups: 25, threads: 22, startedBefore: 3 * 3_600))
        t.append(DemoProcess(1_032, responsible: 1_020, "XCBBuildService",
                             "/Applications/Xcode.app/Contents/SharedFrameworks/XCBuild.framework/Versions/A/PlugIns/XCBBuildService.bundle/Contents/MacOS/XCBBuildService",
                             cpu: (0.07, 0.03), memoryMB: 260, read: 120_000, write: 200_000, watts: 2.2, wakeups: 30, threads: 14, startedBefore: 3 * 3_600))
        for i in 0..<3 {
            t.append(DemoProcess(Int32(4_410 + i), parent: 1_032, responsible: 1_020, "swift-frontend", xcodeBin + "swift-frontend",
                                 args: ["swift-frontend", "-frontend", "-c", "-module-name", "Harbor"], cwd: projects + "harbor",
                                 cpu: (0.17, 0.06), memoryMB: 250, read: 900_000, write: 300_000, watts: 2.6, wakeups: 5, threads: 3, startedBefore: 600))
        }

        // Apple apps.
        t.append(DemoProcess(840, "Music", "/System/Applications/Music.app/Contents/MacOS/Music",
                             cpu: (0.05, 0.01), memoryMB: 185, read: 160_000, write: 4_000, watts: 1.6, wakeups: 45, threads: 24, startedBefore: 6 * 3_600))
        t.append(DemoProcess(851, "Photos", "/System/Applications/Photos.app/Contents/MacOS/Photos",
                             cpu: (0.04, 0.03), memoryMB: 320, read: 450_000, write: 30_000, watts: 1.8, wakeups: 20, threads: 30, startedBefore: 2 * 3_600))
        t.append(DemoProcess(863, "Mail", "/System/Applications/Mail.app/Contents/MacOS/Mail",
                             cpu: (0.02, 0.01), memoryMB: 210, read: 20_000, write: 15_000, watts: 1.5, wakeups: 15, threads: 26, startedBefore: day))
        t.append(DemoProcess(907, responsible: 863, "com.apple.WebKit.WebContent", webContent,
                             cpu: (0.01, 0.005), memoryMB: 80, watts: 1.5, wakeups: 6, threads: 12, startedBefore: day))

        // Terminal, two shells, and the coding agents running in them.
        t.append(DemoProcess(1_101, "Terminal", "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal",
                             cpu: (0.03, 0.01), memoryMB: 92, watts: 1.6, wakeups: 25, threads: 9, startedBefore: 8 * 3_600))
        for (i, folder) in ["atlas", "lumen"].enumerated() {
            let login = Int32(1_110 + i * 10), shell = login + 1
            t.append(DemoProcess(login, parent: 1_101, responsible: 1_101, "login", "/usr/bin/login", args: ["login", "-pf", "demo"],
                                 cpu: (0.0005, 0.0002), memoryMB: 2, watts: 1, wakeups: 0.1, threads: 2, startedBefore: 7 * 3_600))
            t.append(DemoProcess(shell, parent: login, responsible: 1_101, "zsh", "/bin/zsh", args: ["-zsh"], cwd: projects + folder,
                                 cpu: (0.001, 0.0005), memoryMB: 4, watts: 1, wakeups: 0.2, threads: 1, startedBefore: 7 * 3_600))
        }
        // Claude Code in atlas, building it with SwiftPM.
        t.append(DemoProcess(2_201, parent: 1_111, responsible: 1_101, "claude", "/Users/demo/.local/share/claude/versions/2.1.0",
                             args: ["claude"], cwd: projects + "atlas",
                             cpu: (0.14, 0.08), memoryMB: 420, read: 30_000, write: 40_000, watts: 1.9, wakeups: 55, threads: 19, startedBefore: 2 * 3_600))
        t.append(DemoProcess(2_250, parent: 2_201, responsible: 1_101, "swift-build", xcodeBin + "swift-build",
                             args: ["swift-build", "--build-tests"], cwd: projects + "atlas",
                             cpu: (0.05, 0.02), memoryMB: 120, read: 200_000, write: 150_000, watts: 2.2, wakeups: 20, threads: 8, startedBefore: 240))
        for i in 0..<2 {
            t.append(DemoProcess(Int32(2_260 + i), parent: 2_250, responsible: 1_101, "swift-frontend", xcodeBin + "swift-frontend",
                                 args: ["swift-frontend", "-frontend", "-c", "-module-name", "AtlasCore"], cwd: projects + "atlas",
                                 cpu: (0.17, 0.09), memoryMB: 300, read: 700_000, write: 250_000, watts: 2.6, wakeups: 5, threads: 3, startedBefore: 180))
        }
        // Codex in lumen, running its test suite with node.
        t.append(DemoProcess(2_301, parent: 1_121, responsible: 1_101, "codex", "/opt/homebrew/bin/codex",
                             args: ["codex"], cwd: projects + "lumen",
                             cpu: (0.06, 0.03), memoryMB: 120, read: 10_000, write: 20_000, watts: 1.9, wakeups: 30, threads: 12, startedBefore: 3_600))
        for i in 0..<2 {
            t.append(DemoProcess(Int32(2_340 + i), parent: 2_301, responsible: 1_101, "node", "/opt/homebrew/bin/node",
                                 args: ["node", projects + "lumen/node_modules/.bin/vitest", "run"], cwd: projects + "lumen",
                                 cpu: (0.12, 0.07), memoryMB: 250, read: 150_000, write: 60_000, watts: 2.3, wakeups: 40, threads: 11, startedBefore: 300))
        }

        // Docker Desktop and its Linux virtual machine.
        t.append(DemoProcess(1_401, "Docker Desktop", "/Applications/Docker.app/Contents/MacOS/Docker Desktop",
                             cpu: (0.02, 0.01), memoryMB: 200, watts: 1.6, wakeups: 15, threads: 28, startedBefore: day))
        t.append(DemoProcess(1_402, parent: 1_401, responsible: 1_401, "com.docker.backend", "/Applications/Docker.app/Contents/MacOS/com.docker.backend",
                             cpu: (0.05, 0.02), memoryMB: 150, read: 20_000, write: 40_000, watts: 1.7, wakeups: 60, threads: 30, startedBefore: day))
        t.append(DemoProcess(1_403, parent: 1_402, responsible: 1_401, "com.docker.build", "/Applications/Docker.app/Contents/MacOS/com.docker.build",
                             cpu: (0.03, 0.01), memoryMB: 50, watts: 1.6, wakeups: 10, threads: 12, startedBefore: day))
        t.append(DemoProcess(1_410, responsible: 1_402, "com.apple.Virtualization.VirtualMachine",
                             "/System/Library/Frameworks/Virtualization.framework/Versions/A/XPCServices/com.apple.Virtualization.VirtualMachine.xpc/Contents/MacOS/com.apple.Virtualization.VirtualMachine",
                             cpu: (0.22, 0.10), memoryMB: 1_230, read: 150_000, write: 800_000, watts: 2.0, wakeups: 250, threads: 18, startedBefore: day))

        // Ollama with a small model loaded.
        t.append(DemoProcess(1_501, "Ollama", "/Applications/Ollama.app/Contents/MacOS/Ollama",
                             cpu: (0.01, 0.005), memoryMB: 40, watts: 1.4, wakeups: 4, threads: 9, startedBefore: day))
        t.append(DemoProcess(1_502, parent: 1_501, responsible: 1_501, "ollama", "/Applications/Ollama.app/Contents/Resources/ollama",
                             args: ["ollama", "serve"], cpu: (0.03, 0.01), memoryMB: 80, watts: 1.6, wakeups: 12, threads: 16, startedBefore: day))
        t.append(DemoProcess(1_530, parent: 1_502, responsible: 1_501, "ollama", "/Applications/Ollama.app/Contents/Resources/ollama",
                             args: ["ollama", "runner", "--model", "/Users/demo/.ollama/models/blobs/sha256-demo-model", "--port", "51234"],
                             cpu: (0.16, 0.14), memoryMB: 1_940, read: 30_000, watts: 2.7, wakeups: 20, threads: 22, startedBefore: 1_800))

        // macOS: apps in CoreServices get their own rows; daemons fold into "macOS".
        let core = "/System/Library/CoreServices/"
        for (pid, name, cpu, mb, threads) in [(611 as Int32, "Finder", 0.010, 110.0, 12), (604, "Dock", 0.005, 75, 6),
                                              (622, "ControlCenter", 0.020, 95, 9), (633, "WindowManager", 0.010, 60, 5)] {
            t.append(DemoProcess(pid, name, core + "\(name).app/Contents/MacOS/\(name)",
                                 cpu: (cpu, cpu * 0.5), memoryMB: mb, watts: 1.3, wakeups: 8, threads: threads, startedBefore: Self.sinceBoot))
        }
        let daemons: [(Int32, String, String, Double, Double, Int)] = [
            (520, "cfprefsd", "/usr/sbin/cfprefsd", 0.010, 9, 4),
            (521, "distnoted", "/usr/sbin/distnoted", 0.010, 5, 3),
            (540, "trustd", "/usr/libexec/trustd", 0.010, 14, 3),
            (660, "cloudd", "/System/Library/PrivateFrameworks/CloudKitDaemon.framework/Support/cloudd", 0.020, 38, 7),
            (662, "bird", "/System/Library/PrivateFrameworks/CloudDocsDaemon.framework/Versions/A/Support/bird", 0.010, 24, 6),
            (690, "photoanalysisd", "/System/Library/PrivateFrameworks/PhotoAnalysis.framework/Versions/A/Support/photoanalysisd", 0.030, 120, 8),
            (3_101, "mdworker_shared", "/System/Library/Frameworks/CoreServices.framework/Versions/A/Frameworks/Metadata.framework/Versions/A/Support/mdworker_shared", 0.012, 18, 4),
            (3_102, "mdworker_shared", "/System/Library/Frameworks/CoreServices.framework/Versions/A/Frameworks/Metadata.framework/Versions/A/Support/mdworker_shared", 0.008, 16, 4),
        ]
        for (pid, name, path, cpu, mb, threads) in daemons {
            t.append(DemoProcess(pid, name, path, cpu: (cpu, cpu * 0.8), memoryMB: mb, read: 15_000, write: 6_000,
                                 watts: 0.7, wakeups: 6, threads: threads, startedBefore: pid > 3_000 ? 900 : Self.sinceBoot))
        }
        // The monitor itself.
        t.append(DemoProcess(selfPid, "Sightglass", "/Applications/Sightglass.app/Contents/MacOS/Sightglass",
                             cpu: (0.015, 0.004), memoryMB: 62, watts: 1.2, wakeups: 2, threads: 7, startedBefore: 600))
        return t
    }()

    /// Seconds before the origin that boot-time daemons started (about three days).
    static let sinceBoot = DemoClock.defaultOrigin - 30
}

// MARK: Sources

struct DemoCPUSource: CPUSource {
    let world: DemoWorld
    /// Ticks per second per core. Any scale works: the calculator uses ratios.
    private static let hz = 10_000.0
    /// Share of the busy cores each core carries; the performance cluster does most of the work.
    private static let weights: [Double] = Array(repeating: 0.72 / 5, count: 5) + Array(repeating: 0.28 / 6, count: 6)

    var coreKinds: [CoreKind] { DemoWorld.coreKinds }

    func readCoreTicks() throws -> [CoreTicks] {
        let t = world.t
        let busy = world.busyIntegral(t)
        return Self.weights.enumerated().map { i, weight in
            // Waves with phases spread evenly round each cluster sum to zero, so the cores differ
            // while their total stays exactly the busy cores of the process table.
            let performance = i < 5
            let position = performance ? i : i - 5
            let count = performance ? 5.0 : 6.0
            let spread = DemoSignal(0, [.init(amplitude: performance ? 0.12 : 0.06, period: performance ? 29 : 37,
                                              phase: 2 * .pi * Double(position) / count)])
            let coreBusy = max(0, weight * busy + spread.integral(t)) * Self.hz
            return CoreTicks(user: bytes(coreBusy * 0.78), system: bytes(coreBusy * 0.22),
                             idle: bytes(t * Self.hz - coreBusy), nice: 0)
        }
    }

    func loadAverage() -> [Double] {
        let t = world.t
        return [0.85 * world.busyCores(t) + 0.4, 3.4 + 0.2 * sin(t / 600), 3.2 + 0.1 * sin(t / 1_800)]
    }
}

struct DemoMemorySource: MemorySource {
    let world: DemoWorld
    private static let gib = Double(1 << 30)

    func readMemory() throws -> MemoryCounters {
        let t = world.t
        let page = 16_384.0
        func pages(_ gigabytes: Double) -> UInt64 { bytes(gigabytes * Self.gib / page) }
        let drift = 0.12 * sin(2 * .pi * t / 300) + 0.04 * sin(2 * .pi * t / 47)
        let app = 8.4 + drift, purgeable = 0.3, external = 3.3
        let free = 1.2 - drift, speculative = 0.2
        var c = MemoryCounters(pageSize: UInt64(page), totalBytes: DemoWorld.memoryBytes,
                               freePages: pages(free), activePages: pages(6.5 + drift), inactivePages: pages(5.2),
                               wiredPages: pages(2.4), compressorPages: pages(1.8), purgeablePages: pages(purgeable),
                               externalPages: pages(external), internalPages: pages(app + purgeable), speculativePages: pages(speculative),
                               swapUsedBytes: bytes(1.25 * Self.gib), swapTotalBytes: 2 << 30, pressureLevel: 1)
        c.uncompressedPagesInCompressor = pages(1.8 * 2.9)
        let since = world.origin - 21_600
        c.pageins = bytes(DemoSignal.wave(40, 30, period: 61, phase: 0.3).integral(from: since, to: t))
        c.pageouts = bytes(DemoSignal.wave(0.5, 0.4, period: 97, phase: 1.1).integral(from: since, to: t))
        c.swapins = bytes(DemoSignal.wave(2, 1.5, period: 83, phase: 2.2).integral(from: since, to: t))
        c.swapouts = bytes(DemoSignal.wave(1, 0.8, period: 71, phase: 0.7).integral(from: since, to: t))
        return c
    }
}

struct DemoNetworkSource: NetworkRouteSource {
    /// Addresses from the documentation range (RFC 5737), the IP counterpart of example.com.
    func routeDetails() -> (router: String?, dns: [String]) { ("192.0.2.1", ["192.0.2.53"]) }

    let world: DemoWorld
    private static let down = DemoSignal(1_400_000, [.init(amplitude: 800_000, period: 47, phase: 0.4),
                                                     .init(amplitude: 400_000, period: 13, phase: 2.1)])
    private static let up = DemoSignal(180_000, [.init(amplitude: 90_000, period: 59, phase: 1.3),
                                                 .init(amplitude: 60_000, period: 11, phase: 0.2)])
    private static let loopback = DemoSignal.wave(60_000, 40_000, period: 19, phase: 0.5)

    func readInterfaces() throws -> [InterfaceCounters] {
        let t = world.t, since = world.origin - 21_600
        return [
            InterfaceCounters(name: "en0", displayName: "Wi-Fi", kind: .physical, isPrimary: true,
                              receivedBytes: bytes(Self.down.integral(from: since, to: t)),
                              sentBytes: bytes(Self.up.integral(from: since, to: t))),
            InterfaceCounters(name: "lo0", displayName: "Loopback", kind: .loopback, isPrimary: false,
                              receivedBytes: bytes(Self.loopback.integral(from: since, to: t)),
                              sentBytes: bytes(Self.loopback.integral(from: since, to: t))),
        ]
    }
}

struct DemoGPUSource: GPUSource {
    let world: DemoWorld
    func readGPU() -> GPUVitals {
        let t = world.t
        let use = 0.19 + 0.07 * sin(2 * .pi * t / 53 + 0.8) + 0.03 * sin(2 * .pi * t / 11)
        return GPUVitals(utilization: .measured(use), memoryInUseBytes: .measured(bytes((1.9 + 0.1 * sin(t / 90)) * Double(1 << 30))),
                         name: "Apple M3 Pro")
    }
}

struct DemoDiskSpaceSource: DiskSpaceSource {
    func readVolumes() -> [VolumeSpace] {
        [VolumeSpace(name: "Macintosh HD", mountPoint: "/", totalBytes: 494_384_795_648, availableBytes: 180_250_000_000,
                     purgeableBytes: .measured(12_400_000_000), isBoot: true),
         VolumeSpace(name: "Backup", mountPoint: "/Volumes/Backup", totalBytes: 2_000_189_177_856, availableBytes: 1_103_600_000_000,
                     purgeableBytes: .measured(0), isBoot: false)]
    }
}

struct DemoDiskIOSource: DiskIOSource {
    let world: DemoWorld
    private static let read = DemoSignal(4_500_000, [.init(amplitude: 3_000_000, period: 37, phase: 0.2),
                                                     .init(amplitude: 1_000_000, period: 9, phase: 1.4)])
    private static let write = DemoSignal(2_200_000, [.init(amplitude: 1_500_000, period: 41, phase: 2.5),
                                                      .init(amplitude: 400_000, period: 7, phase: 0.9)])
    private static let backup = DemoSignal.constant(4_096)

    func readDiskIO() throws -> DiskIOSnapshot {
        let t = world.t, since = world.origin - 21_600
        return [1: DiskIOCounters(bytesRead: bytes(Self.read.integral(from: since, to: t)),
                                  bytesWritten: bytes(Self.write.integral(from: since, to: t))),
                2: DiskIOCounters(bytesRead: bytes(Self.backup.integral(from: since, to: t)),
                                  bytesWritten: bytes(Self.backup.integral(from: since, to: t)))]
    }
}

struct DemoBatterySource: BatterySource {
    let world: DemoWorld
    func readBattery() -> BatteryVitals {
        // Whole-machine power follows the busy cores: an idle floor plus about 2.2 W per busy core.
        let watts = 3.8 + 2.2 * world.busyCores(world.t)
        let charge = 0.78
        return BatteryVitals(isPresent: true, chargeFraction: .measured(charge), isCharging: .measured(false),
                             isOnACPower: .measured(false), timeRemainingSeconds: .estimated(charge * 72.4 * 3_600 / watts),
                             timeToFullSeconds: .unavailable(String(localized: "Not charging", bundle: .sightglass)), cycleCount: .measured(187),
                             healthFraction: .measured(0.93), adapterWatts: .unavailable(String(localized: "Not connected to power", bundle: .sightglass)),
                             adapterName: nil, systemPowerWatts: .measured(watts))
    }
}

struct DemoThermalSource: ThermalSource {
    let world: DemoWorld
    func readThermal() -> ThermalVitals {
        let t = world.t
        let cpu = 55.5 + 2.5 * sin(2 * .pi * t / 71 + 0.6) + 1.0 * sin(2 * .pi * t / 17)
        let gpu = 47 + 2 * sin(2 * .pi * t / 89 + 1.9)
        let fan = 1_800 + 30 * sin(2 * .pi * t / 101)
        return ThermalVitals(
            cpuTemperatureCelsius: .measured(cpu), gpuTemperatureCelsius: .measured(gpu),
            sensors: [TemperatureSensor(name: "CPU", celsius: cpu + 3.5), TemperatureSensor(name: "GPU", celsius: gpu),
                      TemperatureSensor(name: "SSD", celsius: 41 + 0.5 * sin(t / 200)),
                      TemperatureSensor(name: "Battery", celsius: 31 + 0.3 * sin(t / 300))],
            fans: .measured([Fan(index: 0, rpm: fan, minimumRPM: 1_200, maximumRPM: 5_700),
                             Fan(index: 1, rpm: fan - 25, minimumRPM: 1_200, maximumRPM: 5_700)]),
            pressure: .measured(.nominal))
    }
}

struct DemoProcessSource: ProcessSource {
    let world: DemoWorld

    func sweep(includeThreads: Bool) -> ProcessSweep {
        let t = world.t
        let processes = world.processes.map { world.counters($0, at: t) }
        return ProcessSweep(processes: processes, totalCount: processes.count + DemoWorld.unreadableCount,
                            unreadableCount: DemoWorld.unreadableCount,
                            takenAtMicroseconds: DemoWorld.bootWallMicroseconds + bytes(t * 1e6))
    }

    func counters(for pid: Int32) -> ProcessCounters? {
        world.byPid[pid].map { world.counters(world.processes[$0], at: world.t) }
    }
}

struct DemoTunnelSource: TunnelSource {
    func readTunnel() -> Reading<TunnelStatus> {
        .estimated(TunnelStatus(active: false, interface: nil, fullTunnel: false))
    }
}

struct DemoFrequencySource: ClusterFrequencySource {
    let world: DemoWorld
    func readFrequencies() -> (performance: Reading<Double>, efficiency: Reading<Double>) {
        let t = world.t
        return (.measured(3.45e9 + 0.25e9 * sin(2 * .pi * t / 23)), .measured(2.15e9 + 0.25e9 * sin(2 * .pi * t / 31 + 1)))
    }
}
