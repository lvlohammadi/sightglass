import Foundation
import SightglassEngine
import Testing
@testable import SightglassDeveloper

@Suite struct AppleContainerTests {
    func data(_ name: String) throws -> Data { try Fixture.data("apple-container/\(name)") }

    @Test func absentToolMeansNoRuntimeAndNothingRuns() {
        let runner = ScriptedRunner { _ in CommandResult(status: 0, stdout: Data()) }
        #expect(AppleContainerRuntime(executable: "/nonexistent/container", runner: runner) == nil)
        #expect(runner.recorded.isEmpty)
        // This Mac: not installed, so the default finds nothing.
        if !FileManager.default.isExecutableFile(atPath: AppleContainerRuntime.defaultPath) { #expect(AppleContainerRuntime() == nil) }
    }

    @Test func listParsesBothShapes() throws {
        let list = try AppleContainerJSON.containers(data("list.json"))
        #expect(list.map(\.id) == ["my-web-server", "db"])
        #expect(list[0].state == "running" && list[0].image == "docker.io/library/nginx:latest" && list[0].cpus == 4 && list[0].memoryBytes == 1_073_741_824)
        // A published range of three becomes three ports.
        #expect(list[0].ports.map(\.dockerText) == ["0.0.0.0:8080->80/tcp", "127.0.0.1:9100->9000/udp", "127.0.0.1:9101->9001/udp", "127.0.0.1:9102->9002/udp"])
        #expect(list[1].state == "stopped" && list[1].ports.isEmpty)
        let older = try AppleContainerJSON.containers(data("list-older.json"))
        #expect(older.map(\.id) == ["old-shape"] && older[0].state == "running")
        #expect(throws: CommandError.self) { try AppleContainerJSON.containers(Data("{}".utf8)) }
    }

    @Test func statusAndStats() throws {
        let up = AppleContainerJSON.status(try data("status-running.json"))
        #expect(up.running && up.version == "1.7.1" && up.cpus == 11)
        let down = AppleContainerJSON.status(try data("status-stopped.json"))
        #expect(!down.running && down.state == "not running")
        let stats = try AppleContainerJSON.stats(data("stats.json"))
        #expect(stats.first?.cpuUtilization == 0.0312 && stats.first?.numProcesses == 3)
    }

    @Test func mapsToTheModulesContainerModel() throws {
        let list = try AppleContainerJSON.containers(data("list.json"))
        let stats = try AppleContainerJSON.stats(data("stats.json"))
        let web = list[0].info(stats: stats[0])
        #expect(web.state == "running" && web.name == "my-web-server")
        #expect(abs((web.figures?.cpuPercent.value ?? 0) - 3.12) < 1e-9)
        #expect(web.figures?.memoryUsedBytes == .measured(47_431_680) && web.figures?.memoryLimitBytes == .measured(1_073_741_824))
        #expect(web.figures?.pids == .measured(3) && web.limits?.cpus == 4)
        #expect(web.restartCount.reason != nil)                   // not reported: never zero
        let db = list[1].info(stats: nil)
        #expect(db.state == "exited" && db.figures == nil && db.figuresUnavailableReason == "Not running")
        // Running but statistics not read yet: no figures, with the reason.
        #expect(list[0].info(stats: nil).figuresUnavailableReason == "Statistics not read yet")
    }

    @Test func sampleRunsStatusListAndStatsThroughTheTool() throws {
        let status = try data("status-running.json"), list = try data("list.json"), stats = try data("stats.json")
        let runner = ScriptedRunner { args in
            switch args.first {
            case "system": return CommandResult(status: 0, stdout: status)
            case "ls": return CommandResult(status: 0, stdout: list)
            case "stats": return CommandResult(status: 0, stdout: stats)
            default: return CommandResult(status: 1, stdout: Data())
            }
        }
        let runtime = try #require(AppleContainerRuntime(executable: "/usr/local/bin/container", runner: runner, isExecutable: { _ in true }))
        runtime.readStatistics()
        let state = runtime.sample()
        #expect(state.error == nil && state.version == "1.7.1" && state.name == "Apple container")
        #expect(state.containers.count == 2 && abs((state.containers[0].figures?.cpuPercent.value ?? 0) - 3.12) < 1e-9)
        #expect(runner.recorded.contains(["system", "status", "--format", "json"]))
        #expect(runner.recorded.contains(["ls", "--all", "--format", "json"]))
        #expect(runner.recorded.contains(["stats", "--no-stream", "--format", "json"]))
    }

    @Test func stoppedServiceIsReportedNotSilent() throws {
        let stopped = try data("status-stopped.json")
        let runner = ScriptedRunner { _ in CommandResult(status: 1, stdout: stopped) }
        let runtime = try #require(AppleContainerRuntime(executable: "/x/container", runner: runner, isExecutable: { _ in true }))
        let state = runtime.sample()
        #expect(state.error == "Apple container is not running" && state.containers.isEmpty)
        #expect(runner.recorded == [["system", "status", "--format", "json"]])     // nothing else is tried
    }

    @Test func actionCommands() throws {
        #expect(AppleContainerRuntime.arguments(start: "db") == ["start", "db"])
        #expect(AppleContainerRuntime.arguments(stop: "db") == ["stop", "db"])
        let runner = ScriptedRunner { _ in CommandResult(status: 0, stdout: Data("a\nb\n".utf8)) }
        let runtime = try #require(AppleContainerRuntime(executable: "/x/container", runner: runner, isExecutable: { _ in true }))
        try runtime.restart("db")
        #expect(try runtime.logTail("db", tail: 50) == ["a", "b"])
        #expect(runner.recorded == [["stop", "db"], ["start", "db"], ["logs", "-n", "50", "db"]])
    }
}
