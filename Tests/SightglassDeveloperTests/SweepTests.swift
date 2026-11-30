import Foundation
import Synchronization
import Testing
@testable import SightglassDeveloper

@Suite struct ContainerTopTests {
    @Test func parsesTheRuntimesTopAnswer() {
        let ps = ContainerProcess.parse(titles: ["UID", "PID", "PPID", "C", "STIME", "TTY", "TIME", "CMD"],
                                        rows: [["999", "1", "0", "0", "10:00", "?", "00:00:04", "postgres"],
                                               ["999", "27", "1", "0", "10:00", "?", "00:00:00", "postgres: checkpointer"]])
        #expect(ps == [ContainerProcess(pid: "1", parentPid: "0", command: "postgres", time: "00:00:04"),
                       ContainerProcess(pid: "27", parentPid: "1", command: "postgres: checkpointer", time: "00:00:00")])
        #expect(ContainerProcess.parse(titles: ["USER", "TIME"], rows: [["a", "b"]]).isEmpty)
    }
}

@Suite struct RuntimePruneTests {
    @Test func commandsAreTheRuntimesOwn() {
        let c = PruneCommand.make(.images, socketPath: "/Users/dev/.docker/run/docker.sock", docker: "/usr/local/bin/docker")
        #expect(c.displayString == "/usr/local/bin/docker -H unix:///Users/dev/.docker/run/docker.sock image prune --all --force")
        #expect(PruneCommand.make(.buildCache, socketPath: "/s", docker: "d").arguments.suffix(2) == ["prune", "--force"])
        #expect(PruneCommand.make(.volumes, socketPath: "/s", docker: "d").arguments.contains("volume"))
        #expect(PruneKind.allCases.map(\.title) == ["Images", "Containers", "Local volumes", "Build cache"])
    }

    @Test func outputIsStreamedLineByLine() async throws {
        let lines = Mutex<[String]>([])
        let status = try await StreamingCommand.run("/bin/sh", ["-c", "echo one; echo two 1>&2; printf three"]) { l in lines.withLock { $0.append(l) } }
        #expect(status == 0)
        #expect(Set(lines.withLock { $0 }) == ["one", "two", "three"])
        #expect(try await StreamingCommand.run("/bin/sh", ["-c", "exit 3"]) { _ in } == 3)
    }
}

@Suite struct KubernetesReaderTests {
    static func data(_ s: String) -> Data { Data(s.utf8) }

    static let localConfig = #"{"current-context":"kind-shop","clusters":[{"name":"kind-shop","cluster":{"server":"https://127.0.0.1:6443"}}]}"#
    static let namespaces = #"{"items":[{"metadata":{"name":"shop"}},{"metadata":{"name":"default"}}]}"#
    static let pods = #"""
    {"items":[
     {"metadata":{"name":"api","namespace":"shop"},"spec":{"containers":[{"name":"api"}]},
      "status":{"phase":"Running","containerStatuses":[{"ready":true,"restartCount":0,"state":{}}]}},
     {"metadata":{"name":"worker","namespace":"shop"},"spec":{"containers":[{"name":"w"}]},
      "status":{"phase":"Running","containerStatuses":[{"ready":false,"restartCount":7,"state":{"waiting":{"reason":"CrashLoopBackOff"}}}]}}]}
    """#

    final class Calls: Sendable {
        let list = Mutex<[[String]]>([])
        var all: [[String]] { list.withLock { $0 } }
    }

    func reader(config: String, top: (Int32, String)) -> (KubernetesReader, Calls) {
        let calls = Calls()
        let r = KubernetesReader { args in
            calls.list.withLock { $0.append(args) }
            switch args.first {
            case "config": return (0, Self.data(config))
            case "top": return (top.0, Self.data(top.1))
            default: return (0, Self.data(args.contains("namespaces") ? Self.namespaces : Self.pods))
            }
        }
        return (r, calls)
    }

    @Test func localClusterPodsWithMetrics() throws {
        let (r, _) = reader(config: Self.localConfig, top: (0, "shop api 12m 96Mi\n"))
        let s = try #require(r.read())
        #expect(s.context == "kind-shop" && s.unreadReason == nil && s.namespaces == ["default", "shop"])
        #expect(s.pods.map(\.state) == ["Running", "CrashLoopBackOff"])
        #expect(s.pods[0].ready == "1/1" && s.pods[1].restarts == 7)
        #expect(s.pods[0].cpu.value == 0.012 && s.pods[0].memoryBytes.value == 96 << 20)
        #expect(!s.pods[1].cpu.isAvailable)   // no metrics for it: unknown, not zero
    }

    @Test func metricsAPIMissingLeavesFiguresUnavailable() throws {
        let (r, _) = reader(config: Self.localConfig, top: (1, "error: Metrics API not available"))
        #expect(try #require(r.read()).pods.allSatisfy { !$0.cpu.isAvailable && !$0.memoryBytes.isAvailable })
    }

    @Test func remoteClusterIsNeverAsked() throws {
        let (r, calls) = reader(config: #"{"current-context":"prod","clusters":[{"name":"p","cluster":{"server":"https://k8s.example.com:6443"}}]}"#,
                                top: (0, ""))
        let s = try #require(r.read())
        #expect(s.unreadReason != nil && s.pods.isEmpty)
        #expect(calls.all.map { $0.first } == ["config"])
    }

    @Test func noContextHidesTheSection() {
        let (r, _) = reader(config: #"{"current-context":""}"#, top: (0, ""))
        #expect(r.read() == nil)
        #expect(KubernetesReader.installed(exists: { _ in false }) == nil)
    }

    @Test func quantities() {
        #expect(KubernetesReader.cores("250m") == 0.25 && KubernetesReader.cores("2") == 2)
        #expect(KubernetesReader.bytes("1Gi") == 1_073_741_824 && KubernetesReader.bytes("900Ki") == 921_600)
        #expect(KubernetesReader.isLocal("https://127.0.0.1:6443") && KubernetesReader.isLocal("https://kubernetes.docker.internal:6443"))
        #expect(!KubernetesReader.isLocal("https://10.0.0.5:6443"))
    }
}
