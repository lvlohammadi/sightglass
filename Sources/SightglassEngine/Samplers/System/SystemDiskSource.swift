import Foundation
import IOKit
import Synchronization

/// Space on the volumes Finder shows, including the part macOS can purge.
///
/// Free space is cheap to read (7 µs). The purgeable part comes from the system's
/// cache-delete service and costs 7 to 30 ms, so it is refreshed every five minutes
/// and its last value is kept in between.
public final class SystemDiskSpaceSource: DiskSpaceSource {
    private struct Purgeable: Sendable { var bytes: Int; var readAt: UInt64 }
    private let purgeable = Mutex<[String: Purgeable]>([:])
    private static let purgeableMaxAge: UInt64 = 300_000_000_000

    public init() {}

    public func readVolumes() -> [VolumeSpace] {
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: [.skipHiddenVolumes]) ?? []
        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        return urls.compactMap { mounted in
            // A fresh URL, because resource values are cached on the URL object.
            let url = URL(fileURLWithPath: mounted.path)
            guard let values = try? url.resourceValues(forKeys: [.volumeNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey]),
                  let total = values.volumeTotalCapacity, total > 0,
                  let free = values.volumeAvailableCapacity else { return nil }
            var cached = purgeable.withLock { $0[mounted.path] }
            if cached == nil || now - cached!.readAt > Self.purgeableMaxAge {
                let fresh = URL(fileURLWithPath: mounted.path)
                if let important = (try? fresh.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
                    .volumeAvailableCapacityForImportantUsage {
                    cached = Purgeable(bytes: max(0, Int(important) - free), readAt: now)
                    purgeable.withLock { $0[mounted.path] = cached }
                }
            }
            // Finder's "available" is free plus purgeable.
            let important: Int? = cached.map { free + $0.bytes }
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
/// The driver list is looked up once a minute (disks come and go rarely); the counters
/// are read from it every sample.
public final class SystemDiskIOSource: DiskIOSource {
    private struct Drivers: @unchecked Sendable {
        // IOKit handles, released when replaced; only touched under the mutex.
        var handles: [IOObject] = []
        var readAt: UInt64 = 0
    }
    private let drivers = Mutex(Drivers())
    private static let driversMaxAge: UInt64 = 60_000_000_000

    public init() {}

    public func readDiskIO() throws -> DiskIOCounters {
        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        return try drivers.withLock { cache in
            if cache.handles.isEmpty || now - cache.readAt > Self.driversMaxAge {
                cache.handles = IOKitSupport.services(matchingClass: "IOBlockStorageDriver").map(IOObject.init)
                cache.readAt = now
            }
            var read: UInt64 = 0, written: UInt64 = 0, found = false
            for driver in cache.handles {
                guard let stats = IOKitSupport.property(driver.handle, "Statistics") as? [String: Any] else { continue }
                found = true
                read += (stats["Bytes (Read)"] as? NSNumber)?.uint64Value ?? 0
                written += (stats["Bytes (Write)"] as? NSNumber)?.uint64Value ?? 0
            }
            guard found else { throw SourceError("No disk reported read and write statistics") }
            return DiskIOCounters(bytesRead: read, bytesWritten: written)
        }
    }
}
