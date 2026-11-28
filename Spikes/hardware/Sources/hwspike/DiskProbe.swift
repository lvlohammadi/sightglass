import Foundation
import IOKit

struct VolumeSpace {
    var name: String
    var total: Int64
    var available: Int64          // volumeAvailableCapacity (what statfs f_bavail says)
    var importantUsage: Int64     // includes purgeable; what Finder shows as "available"
    var opportunisticUsage: Int64
    var isInternal: Bool?
    var isRemovable: Bool?
    var isLocal: Bool?
    var isRoot: Bool?
}

let volumeKeys: Set<URLResourceKey> = [
    .volumeNameKey, .volumeLocalizedNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey,
    .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityForOpportunisticUsageKey,
    .volumeIsInternalKey, .volumeIsRemovableKey, .volumeIsLocalKey, .volumeIsRootFileSystemKey,
    .volumeIsEjectableKey, .volumeIsBrowsableKey, .volumeLocalizedFormatDescriptionKey, .volumeUUIDStringKey,
]

/// `path` must be turned into a FRESH URL per sample: URL caches resource values.
func readVolumeSpace(path: String, keys: Set<URLResourceKey>) -> VolumeSpace? {
    let url = URL(fileURLWithPath: path)
    guard let v = try? url.resourceValues(forKeys: keys) else { return nil }
    return VolumeSpace(
        name: v.volumeName ?? "?", total: Int64(v.volumeTotalCapacity ?? -1), available: Int64(v.volumeAvailableCapacity ?? -1),
        importantUsage: v.volumeAvailableCapacityForImportantUsage ?? -1,
        opportunisticUsage: v.volumeAvailableCapacityForOpportunisticUsage ?? -1,
        isInternal: v.volumeIsInternal, isRemovable: v.volumeIsRemovable, isLocal: v.volumeIsLocal, isRoot: v.volumeIsRootFileSystem)
}

func readStatfs(path: String) -> (total: UInt64, avail: UInt64, free: UInt64, fsType: String, from: String)? {
    var s = statfs()
    guard statfs(path, &s) == 0 else { return nil }
    let type = withUnsafeBytes(of: s.f_fstypename) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    let from = withUnsafeBytes(of: s.f_mntfromname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    return (UInt64(s.f_blocks) * UInt64(s.f_bsize), UInt64(s.f_bavail) * UInt64(s.f_bsize), UInt64(s.f_bfree) * UInt64(s.f_bsize), type, from)
}

struct DiskIOStats {
    var bsdName: String
    var bytesRead: UInt64
    var bytesWritten: UInt64
    var opsRead: UInt64
    var opsWritten: UInt64
    var timeReadNs: UInt64
    var timeWriteNs: UInt64
}

/// One entry per IOBlockStorageDriver (physical disk). Counters are cumulative since boot.
func readDiskIO(_ drivers: [io_service_t], names: [String]) -> [DiskIOStats] {
    var out: [DiskIOStats] = []
    for (i, d) in drivers.enumerated() {
        guard let st = ioProperty(d, "Statistics") as? [String: Any] else { continue }
        func n(_ k: String) -> UInt64 { (st[k] as? NSNumber)?.uint64Value ?? 0 }
        out.append(DiskIOStats(
            bsdName: names[i], bytesRead: n("Bytes (Read)"), bytesWritten: n("Bytes (Write)"),
            opsRead: n("Operations (Read)"), opsWritten: n("Operations (Write)"),
            timeReadNs: n("Total Time (Read)"), timeWriteNs: n("Total Time (Write)")))
    }
    return out
}

/// BSD name of the whole disk under a block storage driver (child IOMedia → "BSD Name").
func bsdName(ofDriver driver: io_service_t) -> String {
    for child in ioChildren(driver, plane: "IOService") {
        defer { IOObjectRelease(child) }
        if let n = ioProperty(child, "BSD Name") as? String { return n }
    }
    // No IOMedia child: a reader with no media in it (the built-in SD card slot shows up like this).
    var parent: io_registry_entry_t = 0
    if IORegistryEntryGetParentEntry(driver, "IOService", &parent) == KERN_SUCCESS {
        defer { IOObjectRelease(parent) }
        return "<no media: \(ioClassName(parent))>"
    }
    return "?"
}

func probeDisk() {
    section("9. Disk")
    let fm = FileManager.default
    let urls = fm.mountedVolumeURLs(includingResourceValuesForKeys: Array(volumeKeys), options: [.skipHiddenVolumes]) ?? []
    print("  FileManager.mountedVolumeURLs(skipHiddenVolumes): \(urls.count) → \(urls.map(\.path))")
    let allUrls = fm.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: []) ?? []
    print("  without skipHiddenVolumes: \(allUrls.count) → \(allUrls.map(\.path))")
    for u in urls {
        guard let v = try? URL(fileURLWithPath: u.path).resourceValues(forKeys: volumeKeys) else {
            unavailable("resourceValues \(u.path)", "threw")
            continue
        }
        let total = Int64(v.volumeTotalCapacity ?? -1), avail = Int64(v.volumeAvailableCapacity ?? -1)
        let important = v.volumeAvailableCapacityForImportantUsage ?? -1, opp = v.volumeAvailableCapacityForOpportunisticUsage ?? -1
        print("  volume \(u.path): name=\"\(v.volumeName ?? "?")\" localized=\"\(v.volumeLocalizedName ?? "?")\" format=\(v.volumeLocalizedFormatDescription ?? "?") internal=\(String(describing: v.volumeIsInternal)) removable=\(String(describing: v.volumeIsRemovable)) ejectable=\(String(describing: v.volumeIsEjectable)) local=\(String(describing: v.volumeIsLocal)) root=\(String(describing: v.volumeIsRootFileSystem)) browsable=\(String(describing: v.volumeIsBrowsable))")
        print("    total=\(total) (\(fmtBytes(UInt64(max(total, 0)))))  available=\(avail) (\(fmtBytes(UInt64(max(avail, 0)))))  importantUsage=\(important) (\(fmtBytes(UInt64(max(important, 0)))))  opportunisticUsage=\(opp) (\(fmtBytes(UInt64(max(opp, 0)))))")
        print("    purgeable ≈ importantUsage − available = \(fmtBytes(UInt64(max(important - avail, 0))))")
        if let s = readStatfs(path: u.path) {
            print("    statfs: total=\(s.total) bavail=\(s.avail) bfree=\(s.free) type=\(s.fsType) from=\(s.from)  (bavail == volumeAvailableCapacity: \(Int64(s.avail) == avail))")
        }
    }

    // URL caches resource values: show the gotcha.
    let cachedURL = URL(fileURLWithPath: "/")
    bench("volume space, SAME URL reused (cached → misleadingly cheap)") {
        _ = try? cachedURL.resourceValues(forKeys: [.volumeAvailableCapacityKey, .volumeAvailableCapacityForImportantUsageKey])
    }
    bench("volume total+available only (fresh URL)") {
        _ = readVolumeSpace(path: "/", keys: [.volumeTotalCapacityKey, .volumeAvailableCapacityKey])
    }
    bench("volume availableForImportantUsage only (fresh URL)", iterations: 200) {
        _ = readVolumeSpace(path: "/", keys: [.volumeAvailableCapacityForImportantUsageKey])
    }
    bench("volume availableForOpportunisticUsage only (fresh URL)", iterations: 200) {
        _ = readVolumeSpace(path: "/", keys: [.volumeAvailableCapacityForOpportunisticUsageKey])
    }
    bench("volume all 4 capacity keys (fresh URL)", iterations: 200) {
        _ = readVolumeSpace(path: "/", keys: [.volumeTotalCapacityKey, .volumeAvailableCapacityKey, .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityForOpportunisticUsageKey])
    }
    bench("volume all 4 capacity keys (fresh URL)", iterations: 200, gapMs: 50) {
        _ = readVolumeSpace(path: "/", keys: [.volumeTotalCapacityKey, .volumeAvailableCapacityKey, .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityForOpportunisticUsageKey])
    }
    bench("statfs(\"/\")") { _ = readStatfs(path: "/") }
    bench("FileManager.mountedVolumeURLs(skipHiddenVolumes, no keys)", iterations: 200) {
        _ = fm.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: [.skipHiddenVolumes])
    }

    // ---- disk I/O
    let drivers = ioServices(matchingClass: "IOBlockStorageDriver")
    guard !drivers.isEmpty else {
        unavailable("IOBlockStorageDriver", "no services")
        return
    }
    defer { drivers.forEach { IOObjectRelease($0) } }
    let names = drivers.map { bsdName(ofDriver: $0) }
    for (i, d) in drivers.enumerated() {
        if let st = ioProperty(d, "Statistics") as? [String: Any] {
            print("  IOBlockStorageDriver[\(names[i])] Statistics: " + st.keys.sorted().map { "\"\($0)\"=\(st[$0]!)" }.joined(separator: ", "))
        }
    }
    let before = readDiskIO(drivers, names: names)
    // Generate a little write traffic so the delta is visible.
    let tmp = NSTemporaryDirectory() + "sightglass-spike-\(getpid()).bin"
    let blob = Data(count: 32 * 1024 * 1024)
    try? blob.write(to: URL(fileURLWithPath: tmp))
    let fd = open(tmp, O_RDONLY)
    if fd >= 0 {
        fsync(fd)
        close(fd)
    }
    usleep(1_000_000)
    let after = readDiskIO(drivers, names: names)
    try? FileManager.default.removeItem(atPath: tmp)
    for (b, a) in zip(before, after) {
        print("  \(a.bsdName) over ~1 s (with a 32 MiB test write): read \(a.bytesRead &- b.bytesRead) B / \(a.opsRead &- b.opsRead) ops, written \(a.bytesWritten &- b.bytesWritten) B / \(a.opsWritten &- b.opsWritten) ops")
    }
    bench("IOBlockStorageDriver Statistics (\(drivers.count) cached drivers)") { _ = readDiskIO(drivers, names: names) }
    bench("IOBlockStorageDriver lookup + names (one-off)", iterations: 200) {
        let d = ioServices(matchingClass: "IOBlockStorageDriver")
        _ = d.map { bsdName(ofDriver: $0) }
        d.forEach { IOObjectRelease($0) }
    }
}
