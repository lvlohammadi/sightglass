import AppKit   // SPIKE ONLY: the engine cannot import AppKit. This file exists to show what it would add.
import Darwin

/// 6b. What NSRunningApplication knows that the libproc + Info.plist route does not.
func probeAppKitComparison() {
    header("6b. NSRunningApplication (AppKit, for comparison only)")
    let apps = NSWorkspace.shared.runningApplications
    var policy: [String: Int] = [:]
    for a in apps {
        switch a.activationPolicy {
        case .regular: policy["regular (Dock app)", default: 0] += 1
        case .accessory: policy["accessory (menu bar / agent UI)", default: 0] += 1
        case .prohibited: policy["prohibited (background)", default: 0] += 1
        @unknown default: policy["unknown", default: 0] += 1
        }
    }
    print("NSWorkspace.shared.runningApplications: \(apps.count) entries; activationPolicy: \(policy)")
    for a in apps.filter({ $0.activationPolicy == .regular }).prefix(4) {
        print("  pid \(a.processIdentifier): localizedName=\(a.localizedName ?? "nil") bundleIdentifier=\(a.bundleIdentifier ?? "nil") isActive=\(a.isActive) isHidden=\(a.isHidden) launchDate=\(a.launchDate.map { "\($0)" } ?? "nil") icon=\(a.icon != nil) arch=\(a.executableArchitecture)")
    }
    // How many of our own pids does LaunchServices know at all?
    let kinfo = kinfoProcAll()
    let mine = listAllPids().filter { kinfo[$0]?.uid == getuid() }
    var known = 0
    var helperKnown = 0, helperTotal = 0
    for pid in mine {
        let app = NSRunningApplication(processIdentifier: pid)
        if app != nil { known += 1 }
        if let p = procPath(pid), p.contains("Helper") { helperTotal += 1; if app != nil { helperKnown += 1 } }
    }
    print("NSRunningApplication(processIdentifier:) resolves \(known)/\(mine.count) own-uid pids; app helpers: \(helperKnown)/\(helperTotal)")
    // Does our Info.plist route give the same name / id for regular apps?
    var same = 0, diff: [String] = []
    let regular = apps.filter { $0.activationPolicy == .regular }
    for a in regular {
        guard let path = procPath(a.processIdentifier), let b = outermostAppBundle(path), let id = appIdentity(bundlePath: b) else { diff.append("\(a.localizedName ?? "?"): no bundle found"); continue }
        if id.identifier == a.bundleIdentifier { same += 1 } else { diff.append("\(a.bundleIdentifier ?? "nil") vs \(id.identifier ?? "nil")") }
        if let ln = a.localizedName, ln != (id.displayName ?? id.name) { diff.append("name '\(ln)' vs plist '\(id.displayName ?? id.name ?? "nil")'") }
    }
    print("regular apps: bundle id from Info.plist equals NSRunningApplication.bundleIdentifier for \(same)/\(regular.count); differences: \(diff.prefix(8))")
    let t = measure(runs: 10) { _ = NSWorkspace.shared.runningApplications }
    print("cost NSWorkspace.shared.runningApplications: \(t)")
}
