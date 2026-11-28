import Darwin
import Foundation
import CPrivate

/// Outermost enclosing .app of an executable path ("/Applications/Foo.app/Contents/Frameworks/Foo Helper.app/…" -> "/Applications/Foo.app").
func outermostAppBundle(_ path: String) -> String? {
    var end = path.startIndex
    for comp in path.split(separator: "/", omittingEmptySubsequences: true) {
        end = comp.endIndex
        if comp.hasSuffix(".app") { return String(path[path.startIndex..<end]) }
    }
    return nil
}

struct AppIdentity { var bundlePath: String; var name: String?; var displayName: String?; var identifier: String? }

/// Foundation only. Reads Info.plist directly: no Bundle caching, safe off the main thread.
func appIdentity(bundlePath: String) -> AppIdentity? {
    let url = URL(fileURLWithPath: bundlePath).appendingPathComponent("Contents/Info.plist")
    guard let data = try? Data(contentsOf: url),
          let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return nil }
    return AppIdentity(bundlePath: bundlePath,
                       name: plist["CFBundleName"] as? String,
                       displayName: plist["CFBundleDisplayName"] as? String,
                       identifier: plist["CFBundleIdentifier"] as? String)
}

/// 6. Responsible process and pid -> app.
func probeResponsible() {
    header("6. Responsible process (responsibility_get_pid_responsible_for_pid) and pid -> app")
    let pids = listAllPids()
    let kinfo = kinfoProcAll()
    func nm(_ pid: pid_t) -> String { procName(pid) ?? kinfo[pid]?.comm ?? "?" }

    // ppid walk: highest ancestor below launchd (pid 1)
    func topAncestor(_ pid: pid_t) -> pid_t {
        var cur = pid
        var hops = 0
        while let k = kinfo[cur], k.ppid > 1, hops < 64 { cur = k.ppid; hops += 1 }
        return cur
    }

    var selfResp = 0, otherResp = 0, failed = 0
    var ownSelf = 0, ownOther = 0, ownFail = 0
    var groups: [pid_t: [pid_t]] = [:]
    var disagree = 0, agree = 0
    var respMap: [pid_t: pid_t] = [:]
    for pid in pids where pid > 0 {
        let r = responsibility_get_pid_responsible_for_pid(pid)
        let own = kinfo[pid]?.uid == getuid()
        if r <= 0 { failed += 1; if own { ownFail += 1 }; continue }
        respMap[pid] = r
        groups[r, default: []].append(pid)
        if r == pid { selfResp += 1; if own { ownSelf += 1 } } else { otherResp += 1; if own { ownOther += 1 } }
        if topAncestor(pid) == r { agree += 1 } else { disagree += 1 }
    }
    print("all pids: responsible == self \(selfResp), responsible is another pid \(otherResp), failed (<= 0) \(failed)")
    print("own uid : responsible == self \(ownSelf), another pid \(ownOther), failed \(ownFail)")
    print("responsible pid == top ppid ancestor below launchd: agree \(agree), disagree \(disagree)")

    print("largest groups by responsible pid:")
    for (r, members) in groups.sorted(by: { $0.value.count > $1.value.count }).prefix(14) {
        let path = procPath(r) ?? "?"
        let app = outermostAppBundle(path).flatMap { appIdentity(bundlePath: $0) }
        let id = app.map { " [\($0.name ?? "?") / \($0.identifier ?? "?")]" } ?? ""
        print("  \(r) \(nm(r))\(id): \(members.count) processes")
    }

    // Disagreement examples, own uid only (those are the ones we attribute)
    var shown = 0
    print("examples where responsible != top ppid ancestor (own uid):")
    for pid in pids where kinfo[pid]?.uid == getuid() {
        guard let r = respMap[pid] else { continue }
        let anc = topAncestor(pid)
        if anc != r, shown < 14 {
            print("  \(pid) \(nm(pid)) | ppid \(kinfo[pid]?.ppid ?? -1) \(nm(kinfo[pid]?.ppid ?? -1)) | top ancestor \(anc) \(nm(anc)) | responsible \(r) \(nm(r))")
            shown += 1
        }
    }

    func showKind(_ title: String, limit: Int = 8, _ match: (pid_t, String) -> Bool) {
        print("\(title):")
        var n = 0
        var seen = Set<String>()
        for pid in pids where kinfo[pid]?.uid == getuid() {
            guard let path = procPath(pid), match(pid, path), let r = respMap[pid] else { continue }
            let key = "\(nm(pid))->\(r)"
            if seen.contains(key) { continue }
            seen.insert(key)
            let anc = topAncestor(pid)
            print("  \(pid) \(nm(pid)) -> responsible \(r) \(nm(r)) | top ancestor \(anc) \(nm(anc)) | ppid \(kinfo[pid]?.ppid ?? -1) \(nm(kinfo[pid]?.ppid ?? -1))")
            n += 1
            if n >= limit { break }
        }
        if n == 0 { print("  (none running)") }
    }
    showKind("app helpers (path contains 'Helper')") { _, p in p.contains("Helper") }
    showKind("XPC services (path contains '.xpc/')") { _, p in p.contains(".xpc/") }
    showKind("node / bun / deno / python") { pid, p in
        let n = (p as NSString).lastPathComponent.lowercased()
        return n == "node" || n == "bun" || n == "deno" || n.hasPrefix("python")
    }
    showKind("shells") { _, p in ["zsh", "bash", "fish", "sh"].contains((p as NSString).lastPathComponent) }
    showKind("claude / codex binaries") { _, p in
        let n = (p as NSString).lastPathComponent.lowercased()
        return n.contains("claude") || n.contains("codex")
    }
    showKind("docker") { _, p in p.lowercased().contains("docker") }
    showKind("Virtualization.framework VM services") { _, p in p.contains("Virtualization") }
    // Everything that rolls up to a terminal emulator (what a `node` typed into a terminal would join)
    let terminalIDs: Set<String> = ["com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "com.mitchellh.ghostty",
                                    "net.kovidgoyal.kitty", "org.alacritty", "com.github.wez.wezterm", "co.zeit.hyper"]
    for (r, members) in groups {
        guard let path = procPath(r), let b = outermostAppBundle(path), let id = appIdentity(bundlePath: b)?.identifier, terminalIDs.contains(id) else { continue }
        var names: [String: Int] = [:]
        for m in members { names[nm(m), default: 0] += 1 }
        print("terminal \(id) (pid \(r)) is responsible for: \(names.sorted { $0.key < $1.key }.map { "\($0.key)x\($0.value)" }.joined(separator: ", "))")
    }
    let me = getpid()
    print("self: \(me) -> responsible \(respMap[me] ?? -1) \(nm(respMap[me] ?? -1)); top ancestor \(topAncestor(me)) \(nm(topAncestor(me)))")

    // pid -> app through the bundle
    var bundleHits = 0, noBundle = 0
    var distinct = Set<String>()
    for pid in pids where kinfo[pid]?.uid == getuid() {
        if let p = procPath(pid), let b = outermostAppBundle(p) { bundleHits += 1; distinct.insert(b) } else { noBundle += 1 }
    }
    print("own-uid pids whose executable is inside a .app: \(bundleHits) (in \(distinct.count) distinct bundles); not in a bundle: \(noBundle)")
    for b in distinct.sorted().prefix(6) {
        if let a = appIdentity(bundlePath: b) {
            print("  \(shortenHome(b)): CFBundleName=\(a.name ?? "nil") CFBundleDisplayName=\(a.displayName ?? "nil") CFBundleIdentifier=\(a.identifier ?? "nil")")
        }
    }
    let bundles = Array(distinct)
    let tPlist = measure(runs: 10) { for b in bundles { _ = appIdentity(bundlePath: b) } }
    let tBundle = measure(runs: 10) { for b in bundles { let bu = Bundle(path: b); _ = bu?.bundleIdentifier; _ = bu?.object(forInfoDictionaryKey: "CFBundleName") } }
    print("cost Info.plist read x\(bundles.count): \(tPlist) -> \(f(tPlist.avg / Double(max(bundles.count, 1)) * 1000, 1)) us/bundle (uncached each time)")
    print("cost Foundation Bundle(path:) x\(bundles.count): \(tBundle) (Bundle caches instances after the first run)")

    let tResp = measure(runs: 20) { for pid in pids { _ = responsibility_get_pid_responsible_for_pid(pid) } }
    print("cost responsibility lookup x\(pids.count): \(tResp) -> \(f(tResp.avg / Double(pids.count) * 1000, 2)) us/pid")
}
