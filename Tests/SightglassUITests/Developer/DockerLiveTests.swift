import Foundation
import SightglassDeveloper
import Synchronization
import Testing
@testable import SightglassUI

/// End to end against a real Docker runtime, only with `SG_LIVE_DOCKER_SOCKET` set. Acts only on
/// what it creates (label `sg-test=1`, names `sg-live-*`), never on anything else in the runtime.
@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["SG_LIVE_DOCKER_SOCKET"] != nil))
struct DockerLiveTests {
    static var socket: String { ProcessInfo.processInfo.environment["SG_LIVE_DOCKER_SOCKET"] ?? "" }
    static var runtime: ContainerRuntimeEndpoint { ContainerRuntimeEndpoint(kind: .dockerDesktop, socketPath: socket, resolvedPath: socket) }
    static let docker = "/usr/local/bin/docker"

    @discardableResult
    static func cli(_ args: [String], input: String? = nil) throws -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: docker)
        p.arguments = ["-H", "unix://" + socket] + args
        let out = Pipe(); p.standardOutput = out; p.standardError = out
        let inPipe = Pipe()
        if input != nil { p.standardInput = inPipe }
        try p.run()
        if let input { inPipe.fileHandleForWriting.write(Data(input.utf8)); try? inPipe.fileHandleForWriting.close() }
        p.waitUntilExit()
        return String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func state(_ name: String) throws -> String { try cli(["inspect", "-f", "{{.State.Status}}", name]) }

    @Test func actionsLogsProcessesAndPrune() async throws {
        let name = "sg-live-a"
        try Self.cli(["rm", "-f", name])
        // The id is the last line; a first run prints the image pull before it.
        let id = try Self.cli(["run", "-d", "--name", name, "--label", "sg-test=1", "busybox:1.37",
                               "sh", "-c", "echo hello-from-sg; while true; do sleep 1; done"]).split(separator: "\n").last.map(String.init) ?? ""
        #expect(id.count == 64)
        defer { _ = try? Self.cli(["rm", "-f", name]) }
        try await Task.sleep(for: .seconds(2))

        // Logs and processes inside, through the feed the views use.
        let feed = PreviewDeveloperFeedLive()
        let logs = try await feed.logTail(containerID: id, runtime: Self.runtime)
        #expect(logs.contains { $0.contains("hello-from-sg") })
        let processes = try await feed.containerProcesses(containerID: id, runtime: Self.runtime)
        #expect(processes.contains { $0.command.contains("sleep") || $0.command.contains("sh -c") })
        let top = try Self.cli(["top", name])
        #expect(processes.count == top.split(separator: "\n").count - 1)

        // Stop, start, restart through the same code as the confirmed buttons.
        try await DeveloperActions.perform(.stopContainer(id: id, name: name, runtime: Self.runtime))
        #expect(try Self.state(name) == "exited")
        try await DeveloperActions.perform(.startContainer(id: id, name: name, runtime: Self.runtime))
        #expect(try Self.state(name) == "running")
        let startedBefore = try Self.cli(["inspect", "-f", "{{.State.StartedAt}}", name])
        try await DeveloperActions.perform(.restartContainer(id: id, name: name, runtime: Self.runtime))
        #expect(try Self.state(name) == "running")
        #expect(try Self.cli(["inspect", "-f", "{{.State.StartedAt}}", name]) != startedBefore)

        // Prune: only the image and volume created here, by label.
        try Self.cli(["volume", "create", "--label", "sg-test=1", "sg-live-vol"])
        try Self.cli(["build", "-q", "-t", "sg-live-img:1", "--label", "sg-test=1", "-"], input: "FROM busybox:1.37\nLABEL sg-test=1\n")
        #expect(try Self.cli(["volume", "ls", "-q", "--filter", "label=sg-test=1"]).contains("sg-live-vol"))
        #expect(!(try Self.cli(["images", "-q", "--filter", "label=sg-test=1"])).isEmpty)
        let lines = Mutex<[String]>([])
        let volumes = PruneCommand.make(.volumes, socketPath: Self.socket, docker: Self.docker, filters: ["label=sg-test=1"])
        // Named volumes go only with --all; the product command keeps the runtime's own default.
        let volumesAll = PruneCommand(executable: volumes.executable, arguments: volumes.arguments + ["--all"])
        let s1 = try await feed.prune(volumesAll) { l in lines.withLock { $0.append(l) } }
        let images = PruneCommand.make(.images, socketPath: Self.socket, docker: Self.docker, filters: ["label=sg-test=1"])
        try Self.cli(["rm", "-f", name])   // the container keeps busybox in use, not the labelled image; removed so nothing is held
        let s2 = try await feed.prune(images) { l in lines.withLock { $0.append(l) } }
        #expect(s1 == 0 && s2 == 0)
        #expect(lines.withLock { $0 }.contains { $0.contains("sg-live-vol") })
        #expect(lines.withLock { $0 }.contains { $0.hasPrefix("Total reclaimed space") })
        #expect(try Self.cli(["volume", "ls", "-q", "--filter", "label=sg-test=1"]).isEmpty)
        #expect(try Self.cli(["images", "-q", "--filter", "label=sg-test=1"]).isEmpty)
        print(lines.withLock { $0 }.joined(separator: "\n"))
    }
}

/// The live feed's default implementations (logs, processes, prune), without a store.
final class PreviewDeveloperFeedLive: DeveloperFeed {
    func snapshots() -> AsyncStream<DeveloperEvent> { AsyncStream { $0.finish() } }
    func perform(_ action: DeveloperAction) async throws { try await DeveloperActions.perform(action) }
}
