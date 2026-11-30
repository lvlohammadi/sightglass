import Foundation
import Testing
@testable import SightglassDeveloper

/// `KUBECONFIG` reaches `kubectl`, and nothing else from the environment does.
@Suite struct KubernetesEnvironmentTests {
    @Test func kubeconfigIsPassedThrough() {
        let env = KubernetesReader.commandEnvironment(["KUBECONFIG": "/tmp/scratch.yaml", "SECRET": "x"])
        #expect(env["KUBECONFIG"] == "/tmp/scratch.yaml" && env["SECRET"] == nil && env["PATH"] == "/usr/bin:/bin")
        #expect(KubernetesReader.commandEnvironment([:])["KUBECONFIG"] == nil)
    }
}

/// Runs only with `SG_LIVE_KUBECONFIG` set to a local cluster's config (a throwaway k3s): the
/// reader's view must match `kubectl`'s own.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["SG_LIVE_KUBECONFIG"] != nil))
struct KubernetesLiveTests {
    static var config: String { ProcessInfo.processInfo.environment["SG_LIVE_KUBECONFIG"] ?? "" }

    static func kubectl(_ args: [String]) throws -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/local/bin/kubectl")
        p.arguments = args
        p.environment = ["KUBECONFIG": config, "PATH": "/usr/bin:/bin", "HOME": NSHomeDirectory()]
        let out = Pipe(); p.standardOutput = out; p.standardError = FileHandle.nullDevice
        try p.run(); p.waitUntilExit()
        return String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    }

    @Test func readerMatchesKubectl() throws {
        let reader = try #require(KubernetesReader.installed(environment: ["KUBECONFIG": Self.config]))
        let state = try #require(reader.read())
        #expect(state.unreadReason == nil)
        // Namespaces.
        let ns = try Self.kubectl(["get", "namespaces", "--no-headers", "-o", "custom-columns=N:.metadata.name"])
            .split(separator: "\n").map(String.init).sorted()
        #expect(state.namespaces == ns)
        // Pod states as kubectl's STATUS column prints them, and READY and RESTARTS.
        var lines: [String] = []
        for row in try Self.kubectl(["get", "pods", "--all-namespaces", "--no-headers"]).split(separator: "\n") {
            let f = row.split(whereSeparator: \.isWhitespace).map(String.init)
            guard f.count >= 5, let pod = state.pods.first(where: { $0.namespace == f[0] && $0.name == f[1] }) else {
                Issue.record("kubectl lists \(row) but the reader does not"); continue
            }
            lines.append("\(f[0])/\(f[1]) kubectl=\(f[3]) \(f[2]) \(f[4]) reader=\(pod.state) \(pod.ready) \(pod.restarts) cpu=\(pod.cpu.value.map { String($0) } ?? "-") mem=\(pod.memoryBytes.value.map { String($0) } ?? "-")")
            #expect(pod.state == f[3], "\(f[1]): kubectl \(f[3]), reader \(pod.state)")
            #expect(pod.ready == f[2])
            #expect(String(pod.restarts) == f[4])
        }
        #expect(state.pods.count == lines.count)
        // CPU and memory, where the metrics API answers.
        for row in try Self.kubectl(["top", "pods", "--all-namespaces", "--no-headers"]).split(separator: "\n") {
            let f = row.split(whereSeparator: \.isWhitespace).map(String.init)
            guard f.count >= 4, let pod = state.pods.first(where: { $0.namespace == f[0] && $0.name == f[1] }) else { continue }
            #expect(pod.cpu.value == KubernetesReader.cores(f[2]))
            #expect(pod.memoryBytes.value == KubernetesReader.bytes(f[3]))
        }
        print(lines.joined(separator: "\n"))
    }
}

/// The STATUS column, as `kubectl get pods` prints it, from fixtures taken from a live k3s.
@Suite struct KubernetesStatusTests {
    static func pods(_ json: String) -> [KubernetesPod] { KubernetesReader.parsePods(Data(json.utf8), metrics: nil) }

    @Test func terminatedReasonsAndDeletion() {
        let json = #"""
        {"items":[
         {"metadata":{"name":"crasher","namespace":"d"},"status":{"phase":"Running","containerStatuses":[{"ready":false,"restartCount":3,"state":{"terminated":{"reason":"Error","exitCode":1}}}]}},
         {"metadata":{"name":"job","namespace":"d"},"status":{"phase":"Succeeded","containerStatuses":[{"ready":false,"restartCount":0,"state":{"terminated":{"reason":"Completed","exitCode":0}}}]}},
         {"metadata":{"name":"code","namespace":"d"},"status":{"phase":"Failed","containerStatuses":[{"ready":false,"restartCount":0,"state":{"terminated":{"exitCode":2}}}]}},
         {"metadata":{"name":"evicted","namespace":"d"},"status":{"phase":"Failed","reason":"Evicted"}},
         {"metadata":{"name":"going","namespace":"d","deletionTimestamp":"2026-12-01T00:00:00Z"},"status":{"phase":"Running","containerStatuses":[{"ready":true,"restartCount":0,"state":{"running":{}}}]}}]}
        """#
        let byName = Dictionary(uniqueKeysWithValues: Self.pods(json).map { ($0.name, $0.state) })
        #expect(byName == ["crasher": "Error", "job": "Completed", "code": "ExitCode:2", "evicted": "Evicted", "going": "Terminating"])
    }
}
