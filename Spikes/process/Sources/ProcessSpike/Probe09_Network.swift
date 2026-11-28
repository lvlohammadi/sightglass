import Darwin
import Foundation

// Private NetworkStatistics.framework, loaded with dlopen so a missing/changed framework
// degrades to "UNAVAILABLE" instead of a launch-time dyld failure.
//
// C shapes (reverse-engineered; no public header):
//   NStatManagerRef NStatManagerCreate(CFAllocatorRef, dispatch_queue_t, void (^)(NStatSourceRef, void *));
//   void NStatManagerDestroy(NStatManagerRef);
//   void NStatManagerAddAllTCP(NStatManagerRef);   void NStatManagerAddAllUDP(NStatManagerRef);
//   void NStatManagerQueryAllSources(NStatManagerRef, void (^)(void));              // -> counts blocks
//   void NStatManagerQueryAllSourcesDescriptions(NStatManagerRef, void (^)(void));  // -> description blocks
//   void NStatSourceSetDescriptionBlock(NStatSourceRef, void (^)(CFDictionaryRef));
//   void NStatSourceSetCountsBlock(NStatSourceRef, void (^)(CFDictionaryRef));
//   void NStatSourceSetRemovedBlock(NStatSourceRef, void (^)(void));
//   extern CFStringRef kNStatSrcKeyPID, kNStatSrcKeyProcessName, kNStatSrcKeyRxBytes, kNStatSrcKeyTxBytes, …

private typealias NStatNewSourceBlock = @convention(block) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?) -> Void
private typealias NStatDictBlock = @convention(block) (NSDictionary?) -> Void
private typealias NStatVoidBlock = @convention(block) () -> Void
// GOTCHA: block parameters of a @convention(c) function type are NON-escaping by default. The framework keeps
// these blocks, so they must be marked @escaping or Swift traps with
// "closure argument passed as @noescape to Objective-C has escaped".
private typealias NStatManagerCreateFn = @convention(c) (CFAllocator?, DispatchQueue, @escaping NStatNewSourceBlock) -> UnsafeMutableRawPointer?
private typealias NStatManagerVoidFn = @convention(c) (UnsafeMutableRawPointer?) -> Void
private typealias NStatManagerQueryFn = @convention(c) (UnsafeMutableRawPointer?, @escaping NStatVoidBlock) -> Void
private typealias NStatSourceSetDictBlockFn = @convention(c) (UnsafeMutableRawPointer?, @escaping NStatDictBlock) -> Void
private typealias NStatSourceSetVoidBlockFn = @convention(c) (UnsafeMutableRawPointer?, @escaping NStatVoidBlock) -> Void

/// Per-source last-seen values, guarded by a lock (callbacks arrive on the manager's queue).
private final class NStatCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var descriptions: [UnsafeMutableRawPointer: NSDictionary] = [:]
    private var counts: [UnsafeMutableRawPointer: NSDictionary] = [:]
    private var removed = 0
    private var newSources = 0
    func sourceAdded() { lock.lock(); newSources += 1; lock.unlock() }
    func set(description d: NSDictionary, for s: UnsafeMutableRawPointer) { lock.lock(); descriptions[s] = d; lock.unlock() }
    func set(counts d: NSDictionary, for s: UnsafeMutableRawPointer) { lock.lock(); counts[s] = d; lock.unlock() }
    func remove(_ s: UnsafeMutableRawPointer) { lock.lock(); descriptions[s] = nil; counts[s] = nil; removed += 1; lock.unlock() }
    func snapshot() -> (desc: [NSDictionary], counts: [NSDictionary], added: Int, removed: Int) {
        lock.lock(); defer { lock.unlock() }
        return (Array(descriptions.values), Array(counts.values), newSources, removed)
    }
}

private func childrenCPUms() -> Double {
    var ru = rusage()
    getrusage(RUSAGE_CHILDREN, &ru)
    return Double(ru.ru_utime.tv_sec + ru.ru_stime.tv_sec) * 1e3 + Double(ru.ru_utime.tv_usec + ru.ru_stime.tv_usec) / 1e3
}

/// 9. Per-process network bytes.
func probeNetwork() {
    header("9. Per-process network bytes")
    print("(a) rusage_info_v6 has no network byte fields (checked against <sys/resource.h>); proc_taskinfo/proc_bsdinfo have none either.")
    print("    socket_fdinfo (PROC_PIDFDSOCKETINFO) only exposes buffer occupancy (soi_rcv.sbi_cc / soi_snd.sbi_cc), not cumulative bytes.")

    // ---- (b) NetworkStatistics.framework
    var perPidNStat: [Int: (rx: UInt64, tx: UInt64, name: String, flows: Int)] = [:]
    nstat: do {
        let path = "/System/Library/PrivateFrameworks/NetworkStatistics.framework/NetworkStatistics"
        guard let h = dlopen(path, RTLD_LAZY) else {
            unavailable("NetworkStatistics.framework", "dlopen failed: \(String(cString: dlerror()))"); break nstat
        }
        func sym<T>(_ name: String, as: T.Type) -> T? {
            guard let p = dlsym(h, name) else { return nil }
            return unsafeBitCast(p, to: T.self)
        }
        func key(_ name: String) -> String? {
            guard let p = dlsym(h, name) else { return nil }
            return p.assumingMemoryBound(to: Unmanaged<CFString>?.self).pointee?.takeUnretainedValue() as String?
        }
        guard let create = sym("NStatManagerCreate", as: NStatManagerCreateFn.self),
              let addTCP = sym("NStatManagerAddAllTCP", as: NStatManagerVoidFn.self),
              let addUDP = sym("NStatManagerAddAllUDP", as: NStatManagerVoidFn.self),
              let queryDesc = sym("NStatManagerQueryAllSourcesDescriptions", as: NStatManagerQueryFn.self),
              let queryCounts = sym("NStatManagerQueryAllSources", as: NStatManagerQueryFn.self),
              let setDesc = sym("NStatSourceSetDescriptionBlock", as: NStatSourceSetDictBlockFn.self),
              let setCounts = sym("NStatSourceSetCountsBlock", as: NStatSourceSetDictBlockFn.self),
              let setRemoved = sym("NStatSourceSetRemovedBlock", as: NStatSourceSetVoidBlockFn.self),
              let destroy = sym("NStatManagerDestroy", as: NStatManagerVoidFn.self) else {
            unavailable("NetworkStatistics.framework", "one or more NStat* symbols missing"); break nstat
        }
        let keyNames = ["kNStatSrcKeyPID", "kNStatSrcKeyEPID", "kNStatSrcKeyProcessName", "kNStatSrcKeyRxBytes", "kNStatSrcKeyTxBytes",
                        "kNStatSrcKeyRxPackets", "kNStatSrcKeyTxPackets", "kNStatSrcKeyProvider", "kNStatSrcKeyLocal", "kNStatSrcKeyRemote",
                        "kNStatSrcKeyInterface", "kNStatSrcKeyTCPState", "kNStatSrcKeyUUID", "kNStatSrcKeyEUUID",
                        "kNStatSrcKeyRxCellularBytes", "kNStatSrcKeyRxWiFiBytes", "kNStatSrcKeyRxWiredBytes"]
        print("(b) NetworkStatistics.framework loaded. Key constants -> string values:")
        print("    " + keyNames.map { "\($0)=\(key($0).map { "\"\($0)\"" } ?? "MISSING")" }.joined(separator: ", "))
        let kPID = key("kNStatSrcKeyPID") ?? "processID"
        let kName = key("kNStatSrcKeyProcessName") ?? "processName"
        let kRx = key("kNStatSrcKeyRxBytes") ?? "rxBytes"
        let kTx = key("kNStatSrcKeyTxBytes") ?? "txBytes"

        let collector = NStatCollector()
        let queue = DispatchQueue(label: "sightglass.spike.nstat")
        let onNew: NStatNewSourceBlock = { source, _ in
            guard let source else { return }
            collector.sourceAdded()
            setDesc(source) { d in if let d { collector.set(description: d, for: source) } }
            setCounts(source) { d in if let d { collector.set(counts: d, for: source) } }
            setRemoved(source) { collector.remove(source) }
        }
        guard let manager = create(kCFAllocatorDefault, queue, onNew) else {
            unavailable("NetworkStatistics.framework", "NStatManagerCreate returned NULL"); break nstat
        }
        addTCP(manager)
        addUDP(manager)

        func query(_ fn: NStatManagerQueryFn) -> Bool {
            let sem = DispatchSemaphore(value: 0)
            fn(manager) { sem.signal() }
            return sem.wait(timeout: .now() + 5) == .success
        }
        let clock = ContinuousClock()
        let t0 = clock.now
        let okD = query(queryDesc)
        let firstDescMs = ms(clock.now - t0)
        let t1 = clock.now
        let okC = query(queryCounts)
        let firstCountsMs = ms(clock.now - t1)
        guard okD else { unavailable("NetworkStatistics.framework", "description query timed out after 5 s (no callback)"); destroy(manager); break nstat }
        let snap = collector.snapshot()
        print("    first QueryAllSourcesDescriptions: \(f(firstDescMs, 1)) ms (completed \(okD)); QueryAllSources (counts): \(f(firstCountsMs, 1)) ms (completed \(okC))")
        print("    sources announced \(snap.added), with description \(snap.desc.count), with counts \(snap.counts.count), removed \(snap.removed)")
        if let d = snap.desc.first {
            print("    description dictionary keys: \((d.allKeys as? [String] ?? []).sorted().joined(separator: ", "))")
        }
        if let c = snap.counts.first {
            print("    counts dictionary keys: \((c.allKeys as? [String] ?? []).sorted().joined(separator: ", "))")
        }
        // Raw value types of the numeric keys (first source that has any traffic, else the first one)
        let probe = snap.counts.first { (($0[kRx] as? NSNumber)?.uint64Value ?? 0) > 0 } ?? snap.counts.first
        if let probe {
            let show = [kPID, kRx, kTx, "rxPackets", "txPackets", "rxWiFiBytes", "txWiFiBytes", "rxWiredBytes", "provider", "TCPState", "interface", "uniqueProcessID", "epid"]
            print("    value types in one counts dictionary: " + show.map { k in "\(k): \(probe[k].map { "\(type(of: $0))" } ?? "absent")" }.joined(separator: ", "))
        }
        let nonZeroDesc = snap.desc.filter { (($0[kRx] as? NSNumber)?.uint64Value ?? 0) + (($0[kTx] as? NSNumber)?.uint64Value ?? 0) > 0 }.count
        let nonZeroCounts = snap.counts.filter { (($0[kRx] as? NSNumber)?.uint64Value ?? 0) + (($0[kTx] as? NSNumber)?.uint64Value ?? 0) > 0 }.count
        let nonZeroPkts = snap.counts.filter { (($0["rxPackets"] as? NSNumber)?.uint64Value ?? 0) + (($0["txPackets"] as? NSNumber)?.uint64Value ?? 0) > 0 }.count
        print("    sources with non-zero rx+tx bytes: \(nonZeroDesc) of \(snap.desc.count) (description dicts), \(nonZeroCounts) of \(snap.counts.count) (counts dicts); non-zero packets: \(nonZeroPkts)")
        var providers: [String: Int] = [:]
        // Byte counters are only filled in the COUNTS dictionaries (description dictionaries carry zeros).
        for d in snap.counts {
            guard let pid = (d[kPID] as? NSNumber)?.intValue else { continue }
            let rx = (d[kRx] as? NSNumber)?.uint64Value ?? 0, tx = (d[kTx] as? NSNumber)?.uint64Value ?? 0
            let name = d[kName] as? String ?? "?"
            var e = perPidNStat[pid] ?? (0, 0, name, 0)
            e.rx += rx; e.tx += tx; e.flows += 1
            perPidNStat[pid] = e
            providers[(d["provider"] as? String) ?? "?", default: 0] += 1
        }
        let kinfo = kinfoProcAll()
        let ownPids = perPidNStat.keys.filter { kinfo[pid_t($0)]?.uid == getuid() }.count
        print("    providers: \(providers)")
        print("    pids with flows: \(perPidNStat.count) (own uid \(ownPids), other uid/root \(perPidNStat.count - ownPids)) -> other users' flows ARE visible unprivileged: \(perPidNStat.count - ownPids > 0)")
        print("    top by rx+tx (open flows only):")
        for (pid, e) in perPidNStat.sorted(by: { $0.value.rx + $0.value.tx > $1.value.rx + $1.value.tx }).prefix(8) {
            print("      pid \(pid) \(e.name): rx \(e.rx) B, tx \(e.tx) B, \(e.flows) flows")
        }
        let t = measure(runs: 20) { _ = query(queryDesc) }
        print("    cost per QueryAllSourcesDescriptions refresh (\(snap.desc.count) sources): \(t)")
        let tc = measure(runs: 20) { _ = query(queryCounts) }
        print("    cost per QueryAllSources (counts only) refresh: \(tc)")
        destroy(manager)
    }

    // ---- (c) nettop
    let cpu0 = childrenCPUms()
    if let r = run("/usr/bin/nettop", ["-P", "-L", "1", "-x", "-n", "-J", "bytes_in,bytes_out"]) {
        let cpu = childrenCPUms() - cpu0
        let lines = r.out.split(separator: "\n")
        print("(c) nettop -P -L 1 -x -n -J bytes_in,bytes_out: exit \(r.status), \(lines.count) lines, \(f(r.wallMs, 0)) ms wall, \(f(cpu, 0)) ms CPU (child user+sys)")
        print("    header: \(lines.first.map(String.init) ?? "")")
        var nettop: [Int: (rx: UInt64, tx: UInt64)] = [:]
        for line in lines.dropFirst() {
            let c = line.split(separator: ",", omittingEmptySubsequences: false)
            guard c.count >= 3, let dot = c[0].lastIndex(of: "."), let pid = Int(c[0][c[0].index(after: dot)...]),
                  let rx = UInt64(c[1]), let tx = UInt64(c[2]) else { continue }
            nettop[pid] = (rx, tx)
        }
        print("    parsed \(nettop.count) processes (row format: '<name>.<pid>,<bytes_in>,<bytes_out>,')")
        if !perPidNStat.isEmpty {
            let common = Set(nettop.keys).intersection(perPidNStat.keys)
            var close = 0
            for pid in common {
                let a = Double(perPidNStat[pid]!.rx + perPidNStat[pid]!.tx), b = Double(nettop[pid]!.rx + nettop[pid]!.tx)
                if abs(a - b) <= max(4096, 0.05 * max(a, b)) { close += 1 }
            }
            print("    vs NStat: \(common.count) pids in both, \(close) within 5% (samples are a few seconds apart, live flows keep moving)")
            let kinfo = kinfoProcAll()
            let missing = Set(nettop.keys).subtracting(perPidNStat.keys)
            let missingOther = missing.filter { kinfo[pid_t($0)]?.uid != getuid() }.count
            print("    nettop pids NOT visible to our NStat client: \(missing.count) (\(missingOther) of them belong to root/other users)")
        }
        if let slow = run("/usr/bin/nettop", ["-P", "-L", "1", "-x", "-J", "bytes_in,bytes_out"]) {
            print("    WITHOUT -n (name resolution on): \(f(slow.wallMs, 0)) ms wall for the same output")
        }
        let cpu1 = childrenCPUms()
        var walls: [Double] = []
        for _ in 0..<5 { if let rr = run("/usr/bin/nettop", ["-P", "-L", "1", "-x", "-n", "-J", "bytes_in,bytes_out"]) { walls.append(rr.wallMs) } }
        print("    5 more runs: avg \(f(walls.reduce(0, +) / Double(max(walls.count, 1)), 0)) ms wall, \(f((childrenCPUms() - cpu1) / 5, 0)) ms CPU each")
    } else {
        unavailable("nettop", "/usr/bin/nettop not runnable")
    }
}
