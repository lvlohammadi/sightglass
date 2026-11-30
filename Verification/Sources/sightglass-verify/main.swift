import Foundation
import VerifyKit

let usage = """
Usage: sightglass-verify [options]

Runs the built `sightglass` command next to macOS's own tools over the same windows and
prints, for every number it reports, the reference value, the difference and the tolerance.

Options:
  --sightglass <path>   The sightglass binary (default: ../.build/release/sightglass)
  --idle <n>            Rounds with the Mac as it is (default 30)
  --load <n>            Rounds under load made by this tool (default 30; 0 skips load)
  --cpu-workers <n>     Busy child processes during load (default 4)
  --memory <MiB>        Memory held during load (default 1024)
  --disk <MiB/s>        Writes to a temporary folder during load (default 40)
  --loopback <MiB/s>    Loopback transfer during load (default 50)
  --history-db <path>   History file the recorded-history checks read (default: the app's)
  --markdown <file>     Also write the results table as Markdown
  --evidence <file>     Also write the evidence notes
  -h, --help            Show this help

Exit status: 0 when every check passes, 1 when any fails, 64 on a usage error.

       sightglass-verify measure --pid <pid> [--seconds 300]

Measures a running process from outside (CPU time, energy, wakeups and physical footprint
read with proc_pid_rusage every 10 s): the check of the app's own cost against PRD §9.
"""

let argv = CommandLine.arguments
let me = URL(fileURLWithPath: argv[0]).resolvingSymlinksInPath().path

// Hidden child modes used for load generation.
if argv.count >= 2 {
    switch argv[1] {
    case "_burn": LoadChild.burn(maxSeconds: Double(argv[safe: 2] ?? "") ?? 900)
    case "_burn-background": LoadChild.burnInBackground(maxSeconds: Double(argv[safe: 2] ?? "") ?? 900)
    case "_hold-memory": LoadChild.holdMemory(mib: Int(argv[safe: 2] ?? "") ?? 512, maxSeconds: Double(argv[safe: 3] ?? "") ?? 900)
    case "_write-disk": LoadChild.writeDisk(folder: argv[safe: 2] ?? NSTemporaryDirectory(), mibPerSecond: Int(argv[safe: 3] ?? "") ?? 20,
                                            maxSeconds: Double(argv[safe: 4] ?? "") ?? 900)
    case "_loopback": LoadChild.loopback(mibPerSecond: Int(argv[safe: 2] ?? "") ?? 20, maxSeconds: Double(argv[safe: 3] ?? "") ?? 900)
    default: break
    }
}

// `measure`: the cost of a running process (the Sightglass app), from outside.
if argv.count >= 2, argv[1] == "measure" {
    var pid: Int32?, seconds = 300.0
    var j = 2
    while j < argv.count {
        if argv[j] == "--pid", j + 1 < argv.count { pid = Int32(argv[j + 1]); j += 1 }
        else if argv[j] == "--seconds", j + 1 < argv.count { seconds = Double(argv[j + 1]) ?? seconds; j += 1 }
        j += 1
    }
    guard let pid else {
        FileHandle.standardError.write(Data("usage: sightglass-verify measure --pid <pid> [--seconds 300]\n".utf8)); exit(64)
    }
    guard let r = Overhead.measure(pid: pid, seconds: seconds, log: { FileHandle.standardError.write(Data(($0 + "\n").utf8)) }) else {
        FileHandle.standardError.write(Data("could not read process \(pid) for the whole run\n".utf8)); exit(1)
    }
    print(String(format: "pid %d over %.0f s (%d samples): CPU %.3f%% of one core, energy %.4f W, wakeups %.1f/s, footprint median %.1f MiB, peak %.1f MiB, last %.1f MiB",
                 pid, r.seconds, r.samples, r.cpuShareOfOneCore * 100, r.watts, r.wakeupsPerSecond,
                 r.footprintMedian / 1_048_576, r.footprintPeak / 1_048_576, r.footprintLast / 1_048_576))
    exit(0)
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("sightglass-verify: \(message)\n\n\(usage)\n".utf8))
    exit(64)
}

var defaultBinary = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("../.build/release/sightglass").standardized.path
var options = VerifyOptions(sightglass: defaultBinary, selfExecutable: me)
var markdownPath: String?
var evidencePath: String?
var i = 1
while i < argv.count {
    let a = argv[i]
    func value() -> String { i += 1; guard i < argv.count else { fail("\(a) needs a value") }; return argv[i] }
    func int() -> Int { let v = value(); guard let n = Int(v), n >= 0 else { fail("\(a) needs a whole number, got \(v)") }; return n }
    switch a {
    case "-h", "--help": print(usage); exit(0)
    case "--history-db": options.historyDB = URL(fileURLWithPath: value()).absoluteURL.standardized.path
    case "--sightglass": options.sightglass = URL(fileURLWithPath: value()).absoluteURL.standardized.path
    case "--idle": options.idleRounds = int()
    case "--load": options.loadRounds = int()
    case "--cpu-workers": options.load.cpuWorkers = int()
    case "--memory": options.load.memoryMiB = int()
    case "--disk": options.load.diskMiBPerSecond = int()
    case "--loopback": options.load.loopbackMiBPerSecond = int()
    case "--markdown": markdownPath = value()
    case "--evidence": evidencePath = value()
    default: fail("unknown option \(a)")
    }
    i += 1
}
guard FileManager.default.isExecutableFile(atPath: options.sightglass) else {
    fail("no sightglass binary at \(options.sightglass); build it with `swift build -c release --product sightglass` in the repository root")
}

// On Ctrl-C the load children notice their parent is gone and exit within a second.
signal(SIGINT) { _ in exit(130) }

let result = Verifier(options: options).run()
print(Report.terminal(result.summaries))
print("")
for line in result.evidence { print("evidence: " + line) }
let failed = result.summaries.filter { !$0.passed }
print("\n\(result.summaries.count) checks, \(result.summaries.count - failed.count) pass, \(failed.count) fail.")
if let markdownPath { try? Report.markdown(result.summaries).write(toFile: markdownPath, atomically: true, encoding: .utf8) }
if let evidencePath { try? result.evidence.joined(separator: "\n").appending("\n").write(toFile: evidencePath, atomically: true, encoding: .utf8) }
exit(failed.isEmpty ? 0 : 1)

extension Array {
    subscript(safe i: Int) -> Element? { i >= 0 && i < count ? self[i] : nil }
}
