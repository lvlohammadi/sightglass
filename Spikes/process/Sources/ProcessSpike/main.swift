import Darwin
import Foundation
import CPrivate

// Usage: ProcessSpike                 -> run every probe
//        ProcessSpike list rusage ... -> run selected probes
//        ProcessSpike --burn <percent> <seconds> <megabytes>  (child mode used by the accuracy probe)

setvbuf(stdout, nil, _IOLBF, 0)

let args = Array(CommandLine.arguments.dropFirst())
if args.first == "--burn", args.count >= 4,
   let pct = Int(args[1]), let secs = Int(args[2]), let mb = Int(args[3]) {
    burnMain(percent: pct, seconds: secs, megabytes: mb)
}

let probes: [(String, () -> Void)] = [
    ("list", probeProcessList),
    ("rusage", probeRusage),
    ("sweep", probeSweepCost),
    ("accuracy", probeAccuracy),
    ("cwd", probeCwd),
    ("responsible", probeResponsible),
    ("appkit", probeAppKitComparison),
    ("args", probeProcArgs),
    ("ports", probePorts),
    ("network", probeNetwork),
    ("icmp", probeICMP),
    ("docker", probeDocker),
    ("tools", probeCodingTools),
]

let selected = args.isEmpty ? probes : probes.filter { args.contains($0.0) }
if selected.isEmpty {
    print("unknown probe. available: \(probes.map(\.0).joined(separator: " "))")
    exit(2)
}
print("ProcessSpike pid \(getpid()) uid \(getuid()) euid \(geteuid()) | \(ProcessInfo.processInfo.operatingSystemVersionString)")
print("sandboxed (sandbox_check(getpid(), nil, 0)): \(sandboxCheckSelf())")
for (_, fn) in selected { fn() }
