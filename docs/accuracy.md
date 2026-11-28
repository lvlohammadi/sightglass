# Accuracy against top

PRD §9 asks per-app CPU and memory to agree with a reference tool sampled over the same window, to within 2 percentage points of CPU and 5% of memory.

## Method

`scripts/accuracy-check.sh 5` runs both tools over the same window:

1. `top -l 3 -s 5 -o cpu -stats pid,command,cpu,mem` takes three samples five seconds apart.
2. Five seconds after `top` starts (at its second sample), `sightglass top --processes --json --interval 5` takes its two process sweeps five seconds apart, so its window matches `top`'s third sample.
3. Rows are joined by pid; processes under 1% CPU in both tools are left out.

`top`'s second sample is not used. The process spike showed that it under-reports a busy process by about 12% (top's own TIME column advanced 3.06 s in a window where it printed 87.9%).

Memory is compared as the physical footprint (`ri_phys_footprint`), which is what `top`'s MEM column and Activity Monitor show. `top` rounds it to whole megabytes, which accounts for most of the small differences.

## Result, 2026-11-28, MacBook Pro M3 Pro, macOS 27.2.1

| Process | Sightglass CPU | top CPU | Difference | Sightglass memory | top memory | Difference |
|---|---|---|---|---|---|---|
| Spotify Helper (Renderer) | 107.8% | 107.7% | +0.1 | 687.4 MB | 687.0 MB | +0.1% |
| Pingoo | 19.2% | 19.2% | +0.0 | 153.7 MB | 154.0 MB | −0.2% |
| Docker's virtual machine | 15.5% | 15.2% | +0.3 | 4,146.7 MB | 4,147.0 MB | −0.0% |
| Claude Helper | 10.0% | 10.4% | −0.4 | 604.6 MB | 612.0 MB | −1.2% |
| Google Chrome Helper | 9.6% | 9.4% | +0.2 | 163.5 MB | 164.0 MB | −0.3% |
| Claude Helper (Renderer) | 7.6% | 7.9% | −0.3 | 1,168.9 MB | 1,167.0 MB | +0.2% |
| Claude | 6.4% | 6.2% | +0.2 | 339.8 MB | 340.0 MB | −0.0% |
| claude | 5.1% | 4.9% | +0.2 | 351.3 MB | 351.0 MB | +0.1% |
| NotificationCenter | 4.9% | 4.8% | +0.1 | 118.6 MB | 119.0 MB | −0.4% |
| Telegram | 2.3% | 2.3% | +0.0 | 436.0 MB | 436.0 MB | −0.0% |
| MacPacketTunnel | 1.8% | 1.7% | +0.1 | 60.6 MB | 61.0 MB | −0.6% |
| Sightglass | 2.0% | 1.6% | +0.4 | 16.7 MB | 17.0 MB | −1.6% |
| Google Chrome | 1.6% | 1.5% | +0.1 | 398.4 MB | 398.0 MB | +0.1% |

**13 processes. CPU: mean difference 0.18 percentage points, largest 0.37. Memory: mean 0.37%, largest 1.56%.** Both are inside the PRD budget.

CPU is a share of one core, as in `top` and Activity Monitor: 100% is one core fully busy.

The two tools cannot sample at exactly the same instants, so a process whose load changes inside the window can differ by more than this; the check is repeatable with the script.

## What this does not cover

- **Per-app (owner) figures** are sums of these per-process figures, so they inherit the same accuracy; `top` has no per-app view to compare with.
- **Processes of root and other users** cannot be read by Sightglass without the optional helper, so they are not in the comparison. `sightglass top` states how many there are.
- **Other chips.** Only this M3 Pro was checked. PRD §9 asks for recorded fixtures per chip family; the fixture-capture command does not exist yet.
