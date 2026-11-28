import Foundation

// Usage: hwspike [cpu] [memory] [network] [battery] [gpu] [hid] [smc] [ioreport] [thermal] [disk] [facts] [fast]
// No arguments = run everything.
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
    ("thermal", probeThermal),
    ("disk", probeDisk),
    ("fast", probeFastVitals),
]

let wanted = Set(CommandLine.arguments.dropFirst())
let unknown = wanted.subtracting(probes.map(\.0))
if !unknown.isEmpty {
    print("unknown probe(s): \(unknown.sorted()); known: \(probes.map(\.0))")
    exit(2)
}
print("Sightglass hardware spike — \(Date()) — pid \(getpid()) uid \(getuid()) euid \(geteuid())")
for (name, run) in probes where wanted.isEmpty || wanted.contains(name) {
    run()
}
print("\ndone")
