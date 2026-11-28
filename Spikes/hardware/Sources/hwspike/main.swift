import Foundation

// Usage: hwspike [cpu] [memory] [network] [battery] [gpu] [hid] [smc] [ioreport] [thermal] [disk] [facts] [fast]
// No arguments = run every probe. Experiments (netwrap power load gpuload ioscan) run only when named.
setvbuf(stdout, nil, _IOLBF, 0)

let probes: [(String, () -> Void)] = [
    ("facts", probeSystemFacts),
    ("cpu", probeCPU),
    ("memory", probeMemory),
    ("network", probeNetwork),
    ("battery", probeBattery),
    ("gpu", probeGPU),
    ("hid", probeHIDTemperatures),
    ("smc", probeSMC),
    ("ioreport", probeIOReport),
    ("rusage", probeRusageEnergy),
    ("thermal", probeThermal),
    ("disk", probeDisk),
    ("fast", probeFastVitals),
]

// Longer experiments, only run when named.
let experiments: [(String, () -> Void)] = [
    ("netwrap", experimentNetWrap),
    ("power", experimentPowerCadence),
    ("load", experimentLoadResponse),
    ("gpuload", experimentGPULoad),
    ("ioscan", experimentIOReportScan),
]

let wanted = Set(CommandLine.arguments.dropFirst())
let unknown = wanted.subtracting(probes.map(\.0)).subtracting(experiments.map(\.0))
if !unknown.isEmpty {
    print("unknown probe(s): \(unknown.sorted()); known: \(probes.map(\.0))")
    exit(2)
}
print("Sightglass hardware spike — \(Date()) — pid \(getpid()) uid \(getuid()) euid \(geteuid())")
for (name, run) in probes where wanted.isEmpty || wanted.contains(name) {
    run()
}
for (name, run) in experiments where wanted.contains(name) {
    run()
}
print("\ndone")
