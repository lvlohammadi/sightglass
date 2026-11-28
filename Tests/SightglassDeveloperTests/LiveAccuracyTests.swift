import Darwin
import Foundation
import SightglassEngine
import Synchronization
import Testing
@testable import SightglassDeveloper

// Accuracy checks against reference tools on this Mac. Read-only: git runs with
// optional locks off (the reference commands too), Docker is only read through a
// proxy that refuses anything but GET and HEAD, and nothing is started or stopped.
//
// Run with:  SIGHTGLASS_LIVE=1 swift test --filter LiveAccuracy
// Optional:  SIGHTGLASS_LIVE_FOLDERS=~/Developer  SIGHTGLASS_LIVE_EXCLUDE=<folders never to read>
// Each check prints a row: metric | reference | repetitions | median | worst | tolerance | result.

/// One accuracy row; printed and asserted.
struct AccuracyRow {
    var metric: String
    var reference: String
    var differences: [Double]
    var tolerance: Double
    var unit: String
    /// Why an informational row has no tolerance.
    var infoNote = "windows differ"

    var median: Double {
        let s = differences.sorted()
        guard !s.isEmpty else { return .nan }
        return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }
    var worst: Double { differences.max() ?? .nan }
    var passed: Bool { !differences.isEmpty && worst <= tolerance }
    /// An informational row: printed, never asserted.
    var informational: Bool { tolerance.isInfinite }

    func report() {
        func f(_ v: Double) -> String { v == v.rounded() && abs(v) < 1e12 ? String(Int(v)) : String(format: "%.4g", v) }
        let limit = informational ? "n/a (\(infoNote))" : "≤ \(f(tolerance)) \(unit)"
        let result = informational ? "info" : passed ? "pass" : "FAIL"
        print("ACCURACY | \(metric) | \(reference) | \(differences.count) | \(f(median)) \(unit) | \(f(worst)) \(unit) | \(limit) | \(result)")
    }
}

/// Folders the checks look for repositories in: `SIGHTGLASS_LIVE_FOLDERS` (colon-separated), or ~/Developer.
let liveFolders: [String] = ProcessInfo.processInfo.environment["SIGHTGLASS_LIVE_FOLDERS"]
    .map { $0.split(separator: ":").map(String.init) } ?? [NSHomeDirectory() + "/Developer"]
/// Folders the checks must never read: `SIGHTGLASS_LIVE_EXCLUDE` (colon-separated).
let liveExcluded: [String] = (ProcessInfo.processInfo.environment["SIGHTGLASS_LIVE_EXCLUDE"] ?? "")
    .split(separator: ":").map { Paths.real(String($0)) }
func allowed(_ path: String) -> Bool { !liveExcluded.contains { Paths.contains($0, path) } }

func gitRef(_ args: [String], in dir: String) throws -> String {
    let git = try #require(GitLocator.locate())
    let r = try SystemCommandRunner().run(git, ["--no-optional-locks"] + args, environment: GitReader.environment(),
                                          directory: dir, timeout: .seconds(30))
    return r.output
}

@Suite(.tags(.live), .enabled(if: liveEnabled, "set SIGHTGLASS_LIVE=1 to read this Mac"), .serialized)
struct LiveAccuracyTests {
    func liveWorktrees() async throws -> [Worktree] {
        let git = try #require(GitReader.system(timeout: .seconds(30)))
        let candidates = RepositoryDiscovery.worktreeRoots(inFolders: liveFolders).filter(allowed)
        return await WorktreeScanner(git: git).scan(candidates: candidates, measureSizes: false).filter { allowed($0.path) && !$0.isPrunable }
    }

    @Test func worktreesAgainstGitStatus() async throws {
        var branch: [Double] = [], changed: [Double] = [], ahead: [Double] = [], behind: [Double] = [], merged: [Double] = []
        for round in 0..<3 {
            let list = try await liveWorktrees()
            #expect(!list.isEmpty)
            for w in list {
                // The reference, as the task names it (with optional locks off so it does not rewrite the index).
                let out = try gitRef(["status", "--porcelain=v2", "--branch"], in: w.path)
                let lines = out.split(separator: "\n")
                let head = lines.first { $0.hasPrefix("# branch.head ") }.map { String($0.dropFirst("# branch.head ".count)) }
                let refBranch = head == "(detached)" ? nil : head
                let refChanged = lines.filter { !$0.hasPrefix("#") }.count
                let ab = lines.first { $0.hasPrefix("# branch.ab ") }?.split(separator: " ")
                let refAhead = ab.flatMap { Int($0[2].dropFirst()) }, refBehind = ab.flatMap { Int($0[3].dropFirst()) }
                branch.append(refBranch == w.branch ? 0 : 1)
                changed.append(Double(abs((w.changedFiles.value ?? -1) - refChanged)))
                ahead.append(refAhead == w.ahead.value ? 0 : 1)
                behind.append(refBehind == w.behind.value ? 0 : 1)
                if round == 0 && w.changedFiles.value != refChanged {
                    print("DIFF changed \(w.path): sightglass \(String(describing: w.changedFiles.value)) git \(refChanged)")
                }

                if let b = w.branch, !w.isDefaultBranch, w.merged.isAvailable {
                    var refMerged = false
                    for ref in w.mergedInto.isEmpty ? [w.defaultBranch ?? "main", "origin/\(w.defaultBranch ?? "main")"] : w.mergedInto {
                        let names = try gitRef(["branch", "--merged", ref, "--format=%(refname:short)"], in: w.path)
                        if names.split(separator: "\n").contains(where: { $0 == b }) { refMerged = true }
                    }
                    merged.append(refMerged == w.merged.value ? 0 : 1)
                }
            }
        }
        let rows = [
            AccuracyRow(metric: "Worktree branch", reference: "git status --porcelain=v2 --branch", differences: branch, tolerance: 0, unit: "mismatches"),
            AccuracyRow(metric: "Worktree changed entries", reference: "git status --porcelain=v2 --branch", differences: changed, tolerance: 0, unit: "entries"),
            AccuracyRow(metric: "Worktree ahead", reference: "git status --porcelain=v2 --branch", differences: ahead, tolerance: 0, unit: "mismatches"),
            AccuracyRow(metric: "Worktree behind", reference: "git status --porcelain=v2 --branch", differences: behind, tolerance: 0, unit: "mismatches"),
            AccuracyRow(metric: "Worktree merged", reference: "git branch --merged <default>", differences: merged, tolerance: 0, unit: "mismatches"),
        ]
        for r in rows { r.report(); #expect(r.passed, "\(r.metric)") }
    }

    @Test func worktreeSizeAgainstDu() async throws {
        let list = try await liveWorktrees()
        var diffs: [Double] = []
        var changing = 0
        func du(_ path: String) throws -> Double {
            let out = try sh("/usr/bin/du", ["-sk", path])
            return try #require(Double(out.split(separator: "\t").first ?? ""))
        }
        for w in list {
            var compared = 0
            // A worktree another session is building changes while it is read. Bracket each
            // reading between two du runs and compare only when the two agree.
            for _ in 0..<6 where compared < 2 {
                let before = try du(w.path)
                let usage = try DiskUsageCalculator.measure(w.path)
                let after = try du(w.path)
                guard before == after else { changing += 1; continue }
                let d = abs(Double(usage.kilobyteBlocks) - after)
                if d > 0 { print("DIFF size \(w.path): sightglass \(usage.kilobyteBlocks) KB du \(Int(after)) KB") }
                diffs.append(d)
                compared += 1
            }
        }
        print("SIZE readings skipped because the folder changed between the two du runs: \(changing)")
        let row = AccuracyRow(metric: "Worktree size", reference: "du -sk", differences: diffs, tolerance: 0, unit: "KB")
        row.report()
        #expect(row.passed)
    }

    @Test func containersAgainstDockerPs() throws {
        let endpoints = ContainerRuntimeLocator().locate()
        let endpoint = try #require(endpoints.first { $0.kind == .dockerDesktop })
        var idDiffs: [Double] = [], stateDiffs: [Double] = [], portDiffs: [Double] = [], limitDiffs: [Double] = []
        for _ in 0..<3 {
            let mine = ContainerSampler().sample(endpoint)
            let ps = try sh("/usr/local/bin/docker", ["ps", "-a", "--no-trunc", "--format", "{{.ID}}|{{.Names}}|{{.State}}|{{.Ports}}"])
            var reference: [String: (name: String, state: String, ports: Set<String>)] = [:]
            for line in ps.split(separator: "\n") {
                let f = line.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
                guard f.count == 4 else { continue }
                reference[f[0]] = (f[1], f[2], Self.expandPorts(f[3]))
            }
            idDiffs.append(Double(Set(reference.keys).symmetricDifference(mine.containers.map(\.id)).count))
            for c in mine.containers {
                guard let r = reference[c.id] else { continue }
                stateDiffs.append(r.state == c.state && r.name == c.name ? 0 : 1)
                let minePorts = Set(c.ports.map(\.dockerText))
                if minePorts != r.ports { print("DIFF ports \(c.name): sightglass \(minePorts.sorted()) docker \(r.ports.sorted())") }
                portDiffs.append(Double(minePorts.symmetricDifference(r.ports).count))
                let inspect = try sh("/usr/local/bin/docker", ["inspect", "--format", "{{.HostConfig.Memory}} {{.HostConfig.NanoCpus}} {{.RestartCount}}", c.id])
                let v = inspect.split(whereSeparator: \.isWhitespace).compactMap { Int64($0) }
                let refMemory = v.count == 3 && v[0] > 0 ? UInt64(v[0]) : nil
                let refCPUs = v.count == 3 && v[1] > 0 ? Double(v[1]) / 1e9 : nil
                let same = refMemory == c.limits?.memoryBytes && (refCPUs == nil || refCPUs == c.limits?.cpus)
                    && (v.count == 3 ? Int(v[2]) == c.restartCount.value : false)
                limitDiffs.append(same ? 0 : 1)
            }
        }
        let rows = [
            AccuracyRow(metric: "Container list (ids)", reference: "docker ps -a --no-trunc", differences: idDiffs, tolerance: 0, unit: "containers"),
            AccuracyRow(metric: "Container name and state", reference: "docker ps -a", differences: stateDiffs, tolerance: 0, unit: "mismatches"),
            AccuracyRow(metric: "Published ports", reference: "docker ps -a (Ports)", differences: portDiffs, tolerance: 0, unit: "ports"),
            AccuracyRow(metric: "Limits and restart count", reference: "docker inspect (Memory, NanoCpus, RestartCount)", differences: limitDiffs, tolerance: 0, unit: "mismatches"),
        ]
        for r in rows { r.report(); #expect(r.passed, "\(r.metric)") }
    }

    /// "0.0.0.0:7880-7881->7880-7881/tcp, [::]:80->80/tcp, 2019/tcp" → published mappings, one per port.
    static func expandPorts(_ text: String) -> Set<String> {
        var result = Set<String>()
        for item in text.split(separator: ",").map({ $0.trimmingCharacters(in: .whitespaces) }) where item.contains("->") {
            let sides = item.components(separatedBy: "->")
            guard sides.count == 2, let colon = sides[0].lastIndex(of: ":") else { continue }
            let ip = String(sides[0][..<colon])
            let hostRange = sides[0][sides[0].index(after: colon)...].split(separator: "-").compactMap { Int($0) }
            let rest = sides[1].split(separator: "/")
            guard rest.count == 2 else { continue }
            let containerRange = rest[0].split(separator: "-").compactMap { Int($0) }
            guard let h0 = hostRange.first, let c0 = containerRange.first else { continue }
            let count = (hostRange.last ?? h0) - h0
            for i in 0...max(0, count) { result.insert("\(ip):\(h0 + i)->\(c0 + i)/\(rest[1])") }
        }
        return result
    }

    @Test func containerStatsAgainstDockerStatsOnTheSameSample() throws {
        let endpoint = try #require(ContainerRuntimeLocator().locate().first { $0.kind == .dockerDesktop })
        let tmp = try TempDir(); defer { tmp.cleanup() }
        let fmt = DockerStatsFormat.self
        var cpu: [Double] = [], memUsed: [Double] = [], memLimit: [Double] = [], memPct: [Double] = [], net: [Double] = [],
            block: [Double] = [], pids: [Double] = [], exact: [Double] = []
        var independentCPU: [Double] = [], independentMem: [Double] = []
        let independent = ContainerSampler()
        _ = independent.sample(endpoint)

        for rep in 0..<20 {
            let proxy = try RecordingProxy(path: tmp.path + "/p\(rep).sock", upstream: endpoint.socketPath)
            // An independent reading by Sightglass while docker stats takes its own.
            let mineBox = Mutex<RuntimeState?>(nil)
            let t = Thread { mineBox.withLock { $0 = independent.sample(endpoint) } }
            t.start()
            let out = try sh("/usr/local/bin/docker", ["-H", "unix://" + proxy.path, "stats", "--no-stream", "--format", "{{json .}}"])
            while mineBox.withLock({ $0 == nil }) { usleep(10_000) }
            proxy.stop()
            let samples = try proxy.statsResponses()

            struct Line: Decodable { var ID: String; var Name: String; var CPUPerc: String; var MemUsage: String; var MemPerc: String; var NetIO: String; var BlockIO: String; var PIDs: String }
            for raw in out.split(separator: "\n") {
                let line = try JSONDecoder().decode(Line.self, from: Data(raw.utf8))
                guard let stats = samples.first(where: { $0.key.hasPrefix(line.ID) })?.value else {
                    Issue.record("no recorded stats for \(line.Name)"); continue
                }
                let c = ContainerStatsCalculator.cpuPercent(previous: stats.precpuStats, current: stats.cpuStats).value ?? 0
                let used = ContainerStatsCalculator.memoryUsed(stats.memoryStats).value ?? 0
                let limit = ContainerStatsCalculator.memoryLimit(stats.memoryStats).value ?? 0
                let pct = ContainerStatsCalculator.memoryPercent(stats.memoryStats).value ?? 0
                let n = ContainerStatsCalculator.network(stats.networks)
                let b = ContainerStatsCalculator.blockIO(stats.blkioStats)
                let mine = (cpu: fmt.percent(c), mem: "\(fmt.binary(Double(used))) / \(fmt.binary(Double(limit)))", memPct: fmt.percent(pct),
                            net: "\(fmt.decimal(Double(n.received.value ?? 0))) / \(fmt.decimal(Double(n.sent.value ?? 0)))",
                            block: "\(fmt.decimal(Double(b.read.value ?? 0))) / \(fmt.decimal(Double(b.written.value ?? 0)))",
                            pids: String(stats.pidsStats?.current ?? 0))
                func pp(_ s: String) -> Double { Double(s.dropLast()) ?? .nan }
                cpu.append(abs(pp(mine.cpu) - pp(line.CPUPerc)))
                memPct.append(abs(pp(mine.memPct) - pp(line.MemPerc)))
                let memParts = line.MemUsage.components(separatedBy: " / ")
                memUsed.append(fmt.binary(Double(used)) == memParts.first ? 0 : 1)
                memLimit.append(fmt.binary(Double(limit)) == memParts.last ? 0 : 1)
                net.append(mine.net == line.NetIO ? 0 : 1)
                block.append(mine.block == line.BlockIO ? 0 : 1)
                pids.append(mine.pids == line.PIDs ? 0 : 1)
                let all = mine.cpu == line.CPUPerc && mine.mem == line.MemUsage && mine.memPct == line.MemPerc
                    && mine.net == line.NetIO && mine.block == line.BlockIO && mine.pids == line.PIDs
                exact.append(all ? 0 : 1)
                if !all { print("DIFF stats \(line.Name): sightglass \(mine) docker \(line)") }

                if let m = mineBox.withLock({ $0 })?.containers.first(where: { $0.id.hasPrefix(line.ID) })?.figures {
                    // Only windows of a second or more; the first one after priming is a few milliseconds.
                    if let v = m.cpuPercent.value, (m.windowSeconds ?? 0) >= 1 { independentCPU.append(abs(v - pp(line.CPUPerc))) }
                    if let v = m.memoryPercent.value { independentMem.append(abs(v - pp(line.MemPerc))) }
                }
            }
        }
        let rows = [
            AccuracyRow(metric: "Container CPU % (same sample)", reference: "docker stats --no-stream (CPUPerc)", differences: cpu, tolerance: 0, unit: "pp"),
            AccuracyRow(metric: "Container memory used (same sample)", reference: "docker stats (MemUsage, left)", differences: memUsed, tolerance: 0, unit: "mismatches"),
            AccuracyRow(metric: "Container memory limit (same sample)", reference: "docker stats (MemUsage, right)", differences: memLimit, tolerance: 0, unit: "mismatches"),
            AccuracyRow(metric: "Container memory % (same sample)", reference: "docker stats (MemPerc)", differences: memPct, tolerance: 0, unit: "pp"),
            AccuracyRow(metric: "Container network I/O (same sample)", reference: "docker stats (NetIO)", differences: net, tolerance: 0, unit: "mismatches"),
            AccuracyRow(metric: "Container block I/O (same sample)", reference: "docker stats (BlockIO)", differences: block, tolerance: 0, unit: "mismatches"),
            AccuracyRow(metric: "Container PIDs (same sample)", reference: "docker stats (PIDs)", differences: pids, tolerance: 0, unit: "mismatches"),
            AccuracyRow(metric: "Container row, every field byte-identical", reference: "docker stats --no-stream", differences: exact, tolerance: 0, unit: "rows differing"),
            AccuracyRow(metric: "Container CPU % (own one-shot window, concurrent)", reference: "docker stats --no-stream", differences: independentCPU, tolerance: .infinity, unit: "pp"),
            AccuracyRow(metric: "Container memory % (own sample, concurrent)", reference: "docker stats --no-stream", differences: independentMem, tolerance: .infinity, unit: "pp"),
        ]
        for r in rows { r.report(); #expect(r.informational || r.passed, "\(r.metric)") }
    }

    @Test func agentSessionsAgainstPs() async throws {
        var membership: [Double] = [], elapsed: [Double] = [], cpuTime: [Double] = []
        var transient = 0, unreadable = 0
        struct Row { var ppid: Int32; var etime: Double; var time: Double }
        func ps() throws -> [Int32: Row] {
            var rows: [Int32: Row] = [:]
            for line in try sh("/bin/ps", ["-axo", "pid=,ppid=,etime=,time="]).split(separator: "\n") {
                let f = line.split(whereSeparator: \.isWhitespace)
                guard f.count == 4, let pid = Int32(f[0]), let ppid = Int32(f[1]) else { continue }
                rows[pid] = Row(ppid: ppid, etime: Self.seconds(String(f[2])), time: Self.seconds(String(f[3])))
            }
            return rows
        }
        for _ in 0..<10 {
            // Agents start and end tools all the time: read ps just before and just after the
            // sweep, and judge only processes that were there (with the same parent) in both.
            let before = try ps()
            let sweep = SystemProcessSource().sweep()
            let after = try ps()
            var classifier = OwnerClassifier()
            var resolver = WorktreeResolver()
            let sessions = AgentSessionDetector().sessions(in: ProcessWindow(previous: nil, current: sweep, elapsedSeconds: 0),
                                                           classification: classifier.classify(sweep.processes), resolver: &resolver)
            #expect(!sessions.isEmpty, "this check needs at least one running agent")
            let stable = Set(before.keys.filter { after[$0]?.ppid == before[$0]?.ppid })
            // Processes the sweep cannot read (root, other users, setuid tools such as ps) are a
            // known coverage gap of the engine, counted and printed, not compared.
            let readable = Set(sweep.processes.map(\.pid))
            let roots = Set(sessions.map(\.pid))
            for s in sessions where stable.contains(s.pid) {
                var members: Set<Int32> = [s.pid]
                var grew = true
                while grew {
                    grew = false
                    for pid in stable where !members.contains(pid) && !roots.contains(pid) {
                        if let ppid = after[pid]?.ppid, members.contains(ppid) { members.insert(pid); grew = true }
                    }
                }
                let unreadableHere = members.subtracting(readable)
                if !unreadableHere.isEmpty {
                    unreadable += unreadableHere.count
                    print("UNREADABLE under \(s.pid): \(unreadableHere.sorted().map { pid in "\(pid) \(Self.describe(pid))" })")
                }
                members.subtract(unreadableHere)
                let mine = Set(s.pids).intersection(stable)
                transient += s.pids.count - mine.count
                if mine != members { print("DIFF agent \(s.pid): sightglass \(mine.sorted()) ps \(members.sorted())") }
                membership.append(Double(mine.symmetricDifference(members).count))
                if let e0 = before[s.pid]?.etime, let e1 = after[s.pid]?.etime {
                    // etime is whole seconds; the sweep's value must sit inside [before − 1, after + 1].
                    elapsed.append(max(0, (e0 - 1) - s.elapsedSeconds, s.elapsedSeconds - (e1 + 1)))
                }
                // CPU time can only grow: Sightglass's sum must lie between the two ps sums (ps rounds to 0.01 s).
                let low = members.reduce(0.0) { $0 + (before[$1]?.time ?? 0) }
                let high = members.reduce(0.0) { $0 + (after[$1]?.time ?? 0) }
                let mineTime = s.pids.filter(members.contains).reduce(0.0) { acc, pid in
                    acc + Double(sweep.processes.first { $0.pid == pid }?.cpuTimeNanoseconds ?? 0) / 1e9
                }
                let slack = 0.01 * Double(members.count)
                cpuTime.append(max(0, (low - slack) - mineTime, mineTime - (high + slack)))
            }
            try await Task.sleep(for: .milliseconds(300))
        }
        print("AGENT pids skipped because they started or ended between the two ps runs: \(transient); unreadable without elevated access: \(unreadable)")
        let rows = [
            AccuracyRow(metric: "Agent session processes", reference: "ps -axo pid,ppid (descendants of the root)", differences: membership, tolerance: 0, unit: "pids"),
            AccuracyRow(metric: "Agent session elapsed time", reference: "ps etime (before and after)", differences: elapsed, tolerance: 0, unit: "s outside"),
            AccuracyRow(metric: "Agent session CPU time", reference: "ps time, summed (before and after)", differences: cpuTime, tolerance: 0, unit: "s outside"),
        ]
        for r in rows { r.report(); #expect(r.passed, "\(r.metric)") }
    }

    /// User, state and command of a process the sweep could not read, from ps.
    static func describe(_ pid: Int32) -> String {
        let out = (try? sh("/bin/ps", ["-o", "user=,ruser=,stat=,comm=", "-p", String(pid)])) ?? ""
        return out.isEmpty ? "(gone)" : "(" + out.trimmingCharacters(in: .whitespacesAndNewlines) + ")"
    }

    /// "[[dd-]hh:]mm:ss[.ss]" → seconds.
    static func seconds(_ text: String) -> Double {
        var days = 0.0
        var rest = Substring(text)
        if let dash = rest.firstIndex(of: "-") { days = Double(rest[..<dash]) ?? 0; rest = rest[rest.index(after: dash)...] }
        let parts = rest.split(separator: ":").map { Double($0) ?? 0 }
        return days * 86_400 + parts.reduce(0) { $0 * 60 + $1 }
    }
}

/// Forwards connections from a socket of its own to the runtime's socket and records
/// what passes. Only GET and HEAD requests are forwarded; anything else closes the
/// connection before a byte reaches the runtime.
final class RecordingProxy: @unchecked Sendable {
    let path: String
    private let upstream: String
    private let listener: Int32
    private let lock = NSLock()
    private var conversations: [(requests: [String], responses: Data)] = []
    private var threads: [Thread] = []
    private var stopped = false

    init(path: String, upstream: String) throws {
        self.path = path; self.upstream = upstream
        listener = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { raw in raw.copyBytes(from: Array(path.utf8)); raw[path.utf8.count] = 0 }
        let bound = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listener, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        guard bound == 0, listen(listener, 16) == 0 else { throw CommandError("proxy bind failed") }
        let t = Thread { [self] in acceptLoop() }
        t.start()
    }

    func stop() {
        lock.withLock { stopped = true }
        shutdown(listener, SHUT_RDWR); close(listener); unlink(path)
        usleep(50_000)
    }

    private func acceptLoop() {
        while true {
            let client = accept(listener, nil, nil)
            if client < 0 { return }
            let index = lock.withLock { conversations.append(([], Data())); return conversations.count - 1 }
            let t = Thread { [self] in relay(client, index) }
            t.start()
        }
    }

    private func connectUpstream() -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { raw in raw.copyBytes(from: Array(upstream.utf8)); raw[upstream.utf8.count] = 0 }
        _ = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        return fd
    }

    private func relay(_ client: Int32, _ index: Int) {
        let server = connectUpstream()
        var on: Int32 = 1
        setsockopt(server, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        // Runtime → client, recorded.
        let back = Thread { [self] in
            var buffer = [UInt8](repeating: 0, count: 65_536)
            while true {
                let n = read(server, &buffer, buffer.count)
                if n <= 0 { break }
                lock.withLock { conversations[index].responses.append(contentsOf: buffer[0..<n]) }
                _ = buffer.withUnsafeBytes { write(client, $0.baseAddress, n) }
            }
            shutdown(client, SHUT_RDWR)
        }
        back.start()
        // Client → runtime, one request head at a time, GET and HEAD only (these carry no body).
        var pending = Data()
        var buffer = [UInt8](repeating: 0, count: 65_536)
        outer: while true {
            let n = read(client, &buffer, buffer.count)
            if n <= 0 { break }
            pending.append(contentsOf: buffer[0..<n])
            while let end = pending.firstRange(of: Data("\r\n\r\n".utf8)) {
                let head = pending[pending.startIndex..<end.upperBound]
                let line = String(decoding: head.prefix(while: { $0 != 13 }), as: UTF8.self)
                guard line.hasPrefix("GET ") || line.hasPrefix("HEAD ") else { break outer }
                lock.withLock { conversations[index].requests.append(line) }
                _ = Data(head).withUnsafeBytes { write(server, $0.baseAddress, $0.count) }
                pending = Data(pending[end.upperBound...])
            }
        }
        shutdown(server, SHUT_RDWR)
        close(client)
        while back.isExecuting { usleep(1_000) }
        close(server)
    }

    var requestLines: [String] { lock.withLock { conversations.flatMap(\.requests) } }

    /// Container id → the stats document the runtime sent for it.
    func statsResponses() throws -> [String: DockerStats] {
        let recorded = lock.withLock { conversations }
        var result: [String: DockerStats] = [:]
        for conversation in recorded {
            var stream = conversation.responses
            for request in conversation.requests {
                var parser = HTTPResponseParser(maxBytes: 64 << 20, isHead: request.hasPrefix("HEAD "))
                try parser.append(ArraySlice(stream))
                let target = request.split(separator: " ")[1]
                guard let response = try parser.response() else {
                    // docker closes the connection once its JSON decoder has the object, so the
                    // final zero-length chunk may never be recorded. Take the chunks that did arrive.
                    if target.contains("/stats"), let body = Self.chunksSoFar(stream) {
                        result[Self.containerID(target)] = try JSONDecoder().decode(DockerStats.self, from: body)
                    }
                    break
                }
                stream = Data(stream.dropFirst(parser.consumed))
                guard target.contains("/stats") else { continue }
                result[Self.containerID(target)] = try JSONDecoder().decode(DockerStats.self, from: response.body)
            }
        }
        return result
    }

    static func containerID(_ target: Substring) -> String {
        let parts = target.split(separator: "/")
        guard let i = parts.firstIndex(of: "containers"), i + 1 < parts.count else { return "" }
        return String(parts[i + 1])
    }

    /// The body of a chunked response whose terminating chunk is missing.
    static func chunksSoFar(_ stream: Data) -> Data? {
        guard let headEnd = stream.firstRange(of: Data("\r\n\r\n".utf8)) else { return nil }
        var body = Data()
        var index = headEnd.upperBound
        while let lineEnd = stream[index...].firstRange(of: Data("\r\n".utf8)),
              let size = Int(String(decoding: stream[index..<lineEnd.lowerBound], as: UTF8.self), radix: 16), size > 0,
              stream.distance(from: lineEnd.upperBound, to: stream.endIndex) >= size {
            let start = lineEnd.upperBound
            body.append(stream[start..<stream.index(start, offsetBy: size)])
            index = stream.index(start, offsetBy: size)
            if stream.distance(from: index, to: stream.endIndex) >= 2 { index = stream.index(index, offsetBy: 2) } else { break }
        }
        return body.isEmpty ? nil : body
    }
}

@Suite(.tags(.live), .enabled(if: liveEnabled, "set SIGHTGLASS_LIVE=1 to read this Mac"), .serialized)
struct LiveWorkUnitTests {
    /// A real `swift build` of a small package, started from a watched shell, against a `ps`
    /// sampler running every 10 ms over the same tree: every pid the sampler saw must be in the unit.
    @Test func swiftBuildUnitAgainstPsSampler() async throws {
        let tmp = try TempDir(); defer { tmp.cleanup() }
        try tmp.write("pkg/Package.swift", "// swift-tools-version: 6.0\nimport PackageDescription\nlet package = Package(name: \"P\", targets: [.executableTarget(name: \"P\")])\n")
        try tmp.write("pkg/Sources/P/main.swift", "print(1)\n")
        var missing: [Double] = [], extra: [Double] = [], startDiff: [Double] = [], endDiff: [Double] = []
        for round in 0..<3 {
            try? FileManager.default.removeItem(atPath: tmp.path + "/pkg/.build")
            let tracker = WorkUnitTracker(worktreeFor: { _ in nil })
            let shell = try spawnShell("sleep 0.3; cd \(tmp.path)/pkg && exec swift build -q")
            let identity = try #require(ProcessIdentityReader.read(shell))
            let counters = ProcessCounters(pid: shell, parentPid: identity.parentPid, responsiblePid: nil, uid: getuid(),
                                           startTimeMicroseconds: identity.startTimeMicroseconds, name: "sh", executablePath: "/bin/sh",
                                           arguments: ["/bin/sh"], workingDirectory: tmp.path, cpuTimeNanoseconds: 0, footprintBytes: 0,
                                           diskBytesRead: 0, diskBytesWritten: 0, energyNanojoules: 0, wakeups: 0, threadCount: 1)
            var classifier = OwnerClassifier()
            tracker.ingest(ProcessSweep(processes: [counters], totalCount: 1, unreadableCount: 0, takenAtMicroseconds: 0),
                           classification: classifier.classify([counters]))
            // The reference: ps every 10 ms, descendants of the shell.
            let sampled = Mutex<Set<Int32>>([])
            let sampling = Mutex(true)
            let sampler = Thread {
                while sampling.withLock({ $0 }) {
                    if let out = try? sh("/bin/ps", ["-axo", "pid=,ppid="]) {
                        var parent: [Int32: Int32] = [:]
                        for line in out.split(separator: "\n") {
                            let f = line.split(whereSeparator: \.isWhitespace)
                            if f.count == 2, let a = Int32(f[0]), let b = Int32(f[1]) { parent[a] = b }
                        }
                        var tree: Set<Int32> = [shell]
                        var grew = true
                        while grew { grew = false; for (p, pp) in parent where tree.contains(pp) && !tree.contains(p) { tree.insert(p); grew = true } }
                        sampled.withLock { $0.formUnion(tree) }
                    }
                    usleep(10_000)
                }
            }
            sampler.start()
            let status = waitFor(shell)
            let waited = Date()
            sampling.withLock { $0 = false }
            while sampler.isExecuting { usleep(1_000) }
            usleep(300_000)
            tracker.stop()
            #expect(status == 0)
            let unit = try #require(tracker.drainFinished().first { $0.label == "swift build" })
            let members = Set(unit.processes.map(\.pid))
            let reference = sampled.withLock { $0 }.subtracting([shell]).union([unit.root.pid])
            missing.append(Double(reference.subtracting(members).count))
            extra.append(Double(members.subtracting(reference).count))
            startDiff.append(abs(unit.startedAt.timeIntervalSince(identity.startedAt)))
            endDiff.append(abs((unit.endedAt ?? .distantPast).timeIntervalSince(waited)))
            print("UNIT round \(round): \(members.count) processes in the unit, \(reference.count) seen by ps every 10 ms, "
                  + "\(reference.subtracting(members).count) missing from the unit, end exact \(unit.endExact)")
        }
        let rows = [
            AccuracyRow(metric: "Work unit: ps-seen processes missing from the unit", reference: "ps -axo pid,ppid every 10 ms", differences: missing, tolerance: 0, unit: "pids"),
            AccuracyRow(metric: "Work unit: processes only Sightglass saw (quick children)", reference: "ps -axo pid,ppid every 10 ms", differences: extra, tolerance: .infinity, unit: "pids", infoNote: "more is better"),
            AccuracyRow(metric: "Work unit start vs the process's own start", reference: "kinfo_proc p_starttime", differences: startDiff, tolerance: 0.000001, unit: "s"),
            AccuracyRow(metric: "Work unit end vs waitpid returning", reference: "waitpid in the test", differences: endDiff, tolerance: 0.05, unit: "s"),
        ]
        for r in rows { r.report(); #expect(r.informational || r.passed, "\(r.metric)") }
    }
}

/// CPU time this process and its reaped children have used, in seconds.
func cpuSeconds() -> (own: Double, children: Double) {
    var me = rusage(), kids = rusage()
    getrusage(RUSAGE_SELF, &me)
    getrusage(RUSAGE_CHILDREN, &kids)
    func s(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1e6 }
    return (s(me.ru_utime) + s(me.ru_stime), s(kids.ru_utime) + s(kids.ru_stime))
}

@Suite(.tags(.live), .enabled(if: liveEnabled, "set SIGHTGLASS_LIVE=1 to read this Mac"), .serialized)
struct LiveCostTests {
    /// Polls `monitor` `count` times after `warmup` polls; returns median wall ms and mean CPU ms (own, children) per poll.
    func measure(_ monitor: DeveloperMonitor, warmup: Int = 2, count: Int = 10, gap: Duration = .milliseconds(200),
                 advance: (() -> Void)? = nil) async throws -> (wall: Double, own: Double, children: Double, snapshot: DeveloperSnapshot) {
        var last = DeveloperSnapshot.empty()
        for _ in 0..<warmup { last = await monitor.poll(); try await Task.sleep(for: gap) }
        var walls: [Double] = []
        var own = 0.0, children = 0.0
        for _ in 0..<count {
            advance?()
            let c0 = cpuSeconds()
            let t0 = ContinuousClock.now
            last = await monitor.poll()
            walls.append(Double((ContinuousClock.now - t0) / .microseconds(1)) / 1000)
            let c1 = cpuSeconds()
            own += c1.own - c0.own
            children += c1.children - c0.children
            try await Task.sleep(for: gap)
        }
        walls.sort()
        return (walls[walls.count / 2], own / Double(count) * 1000, children / Double(count) * 1000, last)
    }

    func report(_ name: String, _ r: (wall: Double, own: Double, children: Double, snapshot: DeveloperSnapshot)) {
        let s = r.snapshot
        print(String(format: "COST | %@ | wall %.2f ms (median of 10) | CPU %.2f ms own + %.2f ms git | %d worktrees, %d agents, %d runtimes, %d containers",
                     name, r.wall, r.own, r.children, s.worktrees.count, s.agents.count, s.runtimes.count,
                     s.runtimes.reduce(0) { $0 + $1.containers.count }))
    }

    @Test func costOfOnePoll() async throws {
        let excluded = liveExcluded

        // Nothing to find: no runtime socket, no git, and an empty process table (the app's engine sweeps anyway).
        let empty = DeveloperMonitor(configuration: DeveloperConfiguration(measureSizes: false), processes: FakeProcessSource([]),
                                     ports: NoPorts(), git: nil, locator: ContainerRuntimeLocator(candidates: []),
                                     detector: AgentSessionDetector(claudeSessions: nil))
        report("nothing present, module only", try await measure(empty))

        // The same, with this Mac's real process sweep (shared with the engine in the app).
        let sweepOnly = DeveloperMonitor(configuration: DeveloperConfiguration(measureSizes: false), git: nil,
                                         locator: ContainerRuntimeLocator(candidates: []))
        report("no runtime or repository, real process sweep", try await measure(sweepOnly))

        // Work units only: the real sweep plus the tracker (events run on their own thread).
        let unitsOnly = DeveloperMonitor(configuration: DeveloperConfiguration(measureSizes: false), git: nil,
                                         locator: ContainerRuntimeLocator(candidates: []))
        report("no runtime or repository, real sweep + work-unit tracker", try await measure(unitsOnly))
        let noUnits = DeveloperMonitor(configuration: DeveloperConfiguration(measureSizes: false), git: nil,
                                       locator: ContainerRuntimeLocator(candidates: []), workUnits: nil)
        report("same without the work-unit tracker", try await measure(noUnits))

        // Everything on this Mac (Docker Desktop, agents, ~/Developer repositories), git tier not due.
        let clock = ManualClock()
        let full = DeveloperMonitor(configuration: DeveloperConfiguration(folders: [NSHomeDirectory() + "/Developer"], measureSizes: false,
                                                                          excludedPaths: excluded), clock: clock)
        report("steady poll (agents, containers, activity map)", try await measure(full))

        // Every poll on the git tier: active worktrees re-read, idle ones from the cache.
        report("poll with git tier due", try await measure(full, advance: { clock.advance(seconds: 16) }))

        // The very first git pass (every worktree that is active, plus the first idle batch).
        let fresh = DeveloperMonitor(configuration: DeveloperConfiguration(folders: [NSHomeDirectory() + "/Developer"], measureSizes: false,
                                                                           excludedPaths: excluded))
        report("first poll (cold)", try await measure(fresh, warmup: 0, count: 1))
    }
}
