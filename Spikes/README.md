# Spikes (throwaway)

Quarantined M0 hardware-spike code. These are separate Swift packages that the
root package never builds or links. They exist only as evidence for
[`docs/capabilities.md`](../docs/capabilities.md): each folder's `FINDINGS.md`
records what was run on which Mac and what came out.

Do not import anything from here into `Sources/`. Lift a recipe by rewriting it
in the engine, with a test.

- `hardware/`: CPU, memory, network, battery, GPU, temperatures, fans, IOReport, disk.
- `process/`: per-process counters, working directories, responsible process, arguments, ports, per-process network, ICMP, container sockets, coding-tool files.
