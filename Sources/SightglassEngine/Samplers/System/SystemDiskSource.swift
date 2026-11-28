import Foundation
import IOKit

/// Space on the volumes Finder shows, including the part macOS can purge.
public struct SystemDiskSpaceSource: DiskSpaceSource {
    public init() {}

    public func readVolumes() -> [VolumeSpace] {
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: [.skipHiddenVolumes]) ?? []
        let keys: Set<URLResourceKey> = [.volumeNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey,
                                         .volumeAvailableCapacityForImportantUsageKey]
        return urls.compactMap { mounted in
            // A fresh URL, because resource values are cached on the URL object.
            let url = URL(fileURLWithPath: mounted.path)
            guard let values = try? url.resourceValues(forKeys: keys),
                  let total = values.volumeTotalCapacity, total > 0,
                  let free = values.volumeAvailableCapacity else { return nil }
            // "Important usage" is what Finder reports as available: free plus purgeable.
            let important = values.volumeAvailableCapacityForImportantUsage.map { Int($0) }
            let available = max(important ?? free, free)
            let purgeable: Reading<UInt64> = important != nil
                ? .measured(UInt64(max(0, available - free)))
                : .unavailable("macOS did not report purgeable space for this volume")
            return VolumeSpace(name: values.volumeName ?? mounted.lastPathComponent, mountPoint: mounted.path,
                               totalBytes: UInt64(total), availableBytes: UInt64(available),
                               purgeableBytes: purgeable, isBoot: mounted.path == "/")
        }
    }
}

/// Bytes read and written across all physical disks, from the block storage drivers.
public struct SystemDiskIOSource: DiskIOSource {
    public init() {}

    public func readDiskIO() throws -> DiskIOCounters {
        let drivers = IOKitSupport.services(matchingClass: "IOBlockStorageDriver")
        defer { drivers.forEach { IOObjectRelease($0) } }
        var read: UInt64 = 0, written: UInt64 = 0, found = false
        for driver in drivers {
            guard let stats = IOKitSupport.property(driver, "Statistics") as? [String: Any] else { continue }
            found = true
            read += (stats["Bytes (Read)"] as? NSNumber)?.uint64Value ?? 0
            written += (stats["Bytes (Write)"] as? NSNumber)?.uint64Value ?? 0
        }
        guard found else { throw SourceError("No disk reported read and write statistics") }
        return DiskIOCounters(bytesRead: read, bytesWritten: written)
    }
}
