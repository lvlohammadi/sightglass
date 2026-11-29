import Foundation
import Testing
@testable import SightglassUI

@Suite struct SingleInstanceTests {
    private func lockURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("sightglass-instance-\(UUID().uuidString)/instance.lock")
    }

    @Test func firstIsPrimarySecondIsSecondary() {
        let url = lockURL()
        let (first, fd) = SingleInstance.acquire(at: url)
        #expect(first == .primary)
        let (second, other) = SingleInstance.acquire(at: url)
        #expect(second == .secondary)
        #expect(other == -1)
        SingleInstance.release(fd)
    }

    @Test func lockIsFreeAgainWhenTheHolderGoes() {
        let url = lockURL()
        let (_, fd) = SingleInstance.acquire(at: url)
        SingleInstance.release(fd)
        let (again, fd2) = SingleInstance.acquire(at: url)
        #expect(again == .primary)
        SingleInstance.release(fd2)
    }

    @Test func holderWritesItsProcessID() throws {
        let url = lockURL()
        let (_, fd) = SingleInstance.acquire(at: url)
        defer { SingleInstance.release(fd) }
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(text == "\(getpid())\n")
    }

    @Test func unwritableFolderStillLetsTheAppRun() {
        let (outcome, fd) = SingleInstance.acquire(at: URL(fileURLWithPath: "/dev/null/sightglass/instance.lock"))
        guard case .unavailable = outcome else {
            Issue.record("expected unavailable, got \(outcome)"); return
        }
        #expect(fd == -1)
    }
}

@Suite struct RelaunchTests {
    @Test func waitsForThisProcessThenOpensTheQuotedBundle() {
        let args = Relaunch.command(pid: 4242, bundlePath: "/Applications/It's Sightglass.app")
        #expect(args[0] == "/bin/sh" && args[1] == "-c")
        #expect(args[2] == #"while /bin/kill -0 4242 2>/dev/null; do /bin/sleep 0.2; done; /usr/bin/open '/Applications/It'\''s Sightglass.app'"#)
    }
}
