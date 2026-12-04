import Foundation

public struct VerifyOptions: Sendable {
    public var sightglass: String
    /// The history file the recorded-history checks read; nil reads the app's default file.
    public var historyDB: String?
    public var idleRounds = 30
    public var loadRounds = 30
    /// Window of `sightglass vitals`; the product's default is one second.
    public var vitalsInterval = 1
    /// Window of `sightglass top`; the product's default is two seconds.
    public var topInterval = 2
    public var load = LoadGenerator.Plan()
    public var selfExecutable: String
    public var log: @Sendable (String) -> Void = { FileHandle.standardError.write(Data(($0 + "\n").utf8)) }
    public init(sightglass: String, selfExecutable: String) { self.sightglass = sightglass; self.selfExecutable = selfExecutable }
}

/// What one run found: every observation, summarised per phase, plus raw evidence.
public struct VerifyResult: Sendable {
    public var summaries: [Summary]
    public var observations: [String: [Observation]]
    public var evidence: [String]
}

public final class Verifier: @unchecked Sendable {
    let options: VerifyOptions
    let recorder = TickRecorder()
    var observations: [String: [Observation]] = [:]
    var evidence: [String] = []
    var phase = "idle"
    var load: LoadGenerator?
    let ncpu: Int
    let efficiencyCount: Int
    let memsize: Double
    /// Latest per-process owner map (pid -> owner name) from a `top --processes` round.
    var ownerOfPid: [Int32: String] = [:]
    var lastVitalsTotal: Double?
    /// Per-feed windows stated by the last vitals output, wall-clock seconds.
    var stated: [String: (start: Double, end: Double)] = [:]
    var lastVitalsPower: Double?
    var crossPhase: [String: [Double]] = [:]
    /// Where Sightglass's vitals window can be in the current round.
    var windowPlacements: [(start: Double, end: Double)] = []

    public init(options: VerifyOptions) {
        self.options = options
        let s = SysctlText.values(Shell.run("/usr/sbin/sysctl", ["hw.logicalcpu", "hw.perflevel1.logicalcpu", "hw.memsize"]).output)
        ncpu = Int(s["hw.logicalcpu"] ?? "") ?? 0
        efficiencyCount = Int(s["hw.perflevel1.logicalcpu"] ?? "") ?? 0
        memsize = Double(s["hw.memsize"] ?? "") ?? 0
    }

    func add(_ o: Observation) { observations[phase, default: []].append(o) }
    func add(_ list: [Observation]) { observations[phase, default: []].append(contentsOf: list) }
    func note(_ s: String) { evidence.append("[\(phase)] " + s) }
    func remember(_ key: String, _ v: Double?) { if let v { crossPhase[phase + ":" + key, default: []].append(v) } }

    public func run() -> VerifyResult {
        recorder.start()
        defer { recorder.stop(); load?.stop() }
        Thread.sleep(forTimeInterval: 0.3)

        phase = "presentation"
        presentationChecks()

        phase = "idle"
        onceChecks()
        for i in 0..<options.idleRounds {
            options.log("idle round \(i + 1)/\(options.idleRounds)")
            round(index: i)
        }

        if options.loadRounds > 0 {
            phase = "load"
            do {
                let generator = try LoadGenerator(executable: options.selfExecutable)
                load = generator
                // The children stop themselves after `maxSeconds` in case this tool is killed; that
                // must outlast the rounds asked for. A round under load took up to 80 s on a busy
                // Mac: 30 rounds outlived a fixed 30 minutes, and the last rounds measured nothing.
                var plan = options.load
                plan.maxSeconds = max(plan.maxSeconds, options.loadRounds * 240 + 600)
                try generator.start(plan)
                recorder.setChildren(generator.cpuPids)
                note("load: \(options.load.cpuWorkers) busy children, \(options.load.memoryMiB) MiB held, \(options.load.diskMiBPerSecond) MiB/s written in \(generator.folder.path), \(options.load.loopbackMiBPerSecond) MiB/s over loopback port \(generator.loopbackPort.map(String.init) ?? "?")")
                onceChecks()
                for i in 0..<options.loadRounds {
                    // A round without its load compares nothing: stop and say so instead.
                    guard generator.allRunning else {
                        note("a load child stopped before load round \(i + 1); the load phase ends there")
                        break
                    }
                    options.log("load round \(i + 1)/\(options.loadRounds)")
                    round(index: i)
                }
                powerStepCheck()
                recorder.setChildren([])
                generator.stop()
                note("load removed; temporary folder deleted: \(!FileManager.default.fileExists(atPath: generator.folder.path))")
            } catch {
                note("load could not start: \(error)")
            }
            load = nil
        }

        phase = "across phases"
        crossPhaseChecks()

        var summaries: [Summary] = []
        for p in ["presentation", "idle", "load", "across phases"] {
            summaries += Stats.summarize(observations[p] ?? [], phase: p)
        }
        return VerifyResult(summaries: summaries, observations: observations, evidence: evidence)
    }

    func round(index: Int) {
        vitalsRound()
        gpuRound()
        processesRound(index: index)
        ownersRound()
        if index % 3 == 0 { attributionProcessesRound() }
        if phase == "load" {
            networkAppsRound()
            if index == min(8, options.loadRounds - 1) || index == 20 { historyRound() }
        }
    }

    // MARK: Helpers

    func sh(_ path: String, _ args: String...) -> CommandResult { Shell.run(path, args) }

    static func bracket(_ a: Double?, _ b: Double?) -> ClosedRange<Double>? {
        guard let a, let b else { return nil }
        return min(a, b)...max(a, b)
    }

    static func ratePerSecond(_ a: Double?, _ b: Double?, _ seconds: Double) -> Double? {
        guard let a, let b, seconds > 0, b >= a else { return nil }
        return (b - a) / seconds
    }
}
