import Foundation
import SightglassEngine
import Testing
@testable import SightglassDeveloper

@Suite struct WindowAndStatusTests {
    private func sweep(_ processes: [ProcessCounters], at micros: UInt64) -> ProcessSweep {
        ProcessSweep(processes: processes, totalCount: processes.count, unreadableCount: 0, takenAtMicroseconds: micros)
    }

    @Test func aProcessStartedInsideTheWindowCountsFromZero() {
        let before = sweep([process(10, name: "zsh", cpuNs: 0, start: 1_000_000)], at: 100_000_000)
        let after = sweep([process(10, name: "zsh", cpuNs: 0, start: 1_000_000),
                           process(20, name: "swift-build", cpuNs: 1_000_000_000, energyNj: 4_000_000_000, start: 100_500_000)],
                          at: 102_000_000)
        let window = ProcessWindow(previous: before, current: after, elapsedSeconds: 2)
        #expect(window.cpu([20]) == .measured(0.5))
        #expect(window.energy([20]) == .measured(2.0))
    }

    /// A process the earlier sweep failed to read has no baseline: its lifetime total is not
    /// charged to this window.
    @Test func anOlderProcessMissingFromTheEarlierSweepIsNotCounted() {
        let old = process(30, name: "node", cpuNs: 600_000_000_000, energyNj: 900_000_000_000, start: 1_000_000)
        let seen = process(10, name: "zsh", cpuNs: 1_000_000_000, start: 1_000_000)
        let before = sweep([seen], at: 100_000_000)
        var later = seen
        later.cpuTimeNanoseconds = 1_200_000_000
        let after = sweep([later, old], at: 102_000_000)
        let window = ProcessWindow(previous: before, current: after, elapsedSeconds: 2)
        #expect(window.cpu([10, 30]) == .measured(0.1))
        #expect(window.cpu([30]) == .unavailable("Needs two samples"))
        #expect(window.energy([30]) == .unavailable("Needs two samples"))
        // Nothing listed is still a measured zero.
        #expect(window.cpu([]) == .measured(0))
    }

    @Test func waitStatusIsDecoded() {
        #expect(WaitStatus.exitCode(0) == 0)
        #expect(WaitStatus.exitCode(0x0100) == 1)       // exit(1)
        #expect(WaitStatus.exitCode(0x4000) == 64)      // exit(64)
        #expect(WaitStatus.exitCode(9) == -9)           // SIGKILL
        #expect(WaitStatus.exitCode(15) == -15)         // SIGTERM
    }

    @Test func onlyLoopbackAddressesAreALocalCluster() {
        #expect(KubernetesReader.isLocal("https://127.0.0.1:6443"))
        #expect(KubernetesReader.isLocal("https://127.1.2.3:6443"))
        #expect(KubernetesReader.isLocal("https://localhost:6443"))
        #expect(!KubernetesReader.isLocal("https://127.example.com:6443"))
        #expect(!KubernetesReader.isLocal("https://127.0.0.1.example.com:6443"))
        #expect(!KubernetesReader.isLocal("https://127.0.0.256:6443"))
    }
}
