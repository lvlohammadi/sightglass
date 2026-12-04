import Foundation
import IOKit
import Synchronization

/// Space on the volumes Finder shows, including the part macOS can purge.
///
/// Free space is cheap to read (7 µs). The purgeable part comes from the system's
/// cache-delete service and costs 7 to 30 ms, so it is refreshed every five minutes
/// and its last value is kept in between.
/// Purgeable space carried between the system's slow reads of it. Pure, so it is tested.
public enum PurgeableEstimate {
    /// - Parameters:
    ///   - reading: purgeable bytes and the free bytes at the time they were read.
    ///   - freeNow: free bytes now.
    ///   - fresh: whether `reading` was taken in this sample.
    /// - Returns: purgeable now. When free space has grown since the reading, that growth is
    ///   most likely space macOS purged, so it is subtracted; the result is an estimate until
    ///   the next real reading.
    public static func current(reading: (purgeable: Int, freeAtRead: Int)?, freeNow: Int, fresh: Bool) -> Reading<UInt64> {
        guard let reading else { return .unavailable(String(localized: "macOS did not report purgeable space for this volume", bundle: .sightglass)) }
        if fresh { return .measured(UInt64(max(0, reading.purgeable))) }
        let purged = max(0, freeNow - reading.freeAtRead)
        return .estimated(UInt64(max(0, reading.purgeable - purged)))
    }
}

public final class SystemDiskSpaceSource: DiskSpaceSource {
    private struct Purgeable: Sendable { var bytes: Int; var freeAtRead: Int; var readAt: UInt64 }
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
            var fresh = false
            if cached.map({ now - $0.readAt > Self.purgeableMaxAge }) ?? true {
                let url = URL(fileURLWithPath: mounted.path)
                if let important = (try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
                    .volumeAvailableCapacityForImportantUsage {
                    cached = Purgeable(bytes: max(0, Int(important) - free), freeAtRead: free, readAt: now)
                    fresh = true
                    purgeable.withLock { $0[mounted.path] = cached }
                }
            }
            let purgeable = PurgeableEstimate.current(reading: cached.map { ($0.bytes, $0.freeAtRead) }, freeNow: free, fresh: fresh)
            // Finder's "available" is free plus purgeable.
            let available = free + Int(purgeable.value ?? 0)
            return VolumeSpace(name: values.volumeName ?? mounted.lastPathComponent, mountPoint: mounted.path,
                               totalBytes: UInt64(total), availableBytes: UInt64(available),
                               purgeableBytes: purgeable, isBoot: mounted.path == "/", freeBytes: UInt64(max(0, free)))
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

    public func readDiskIO() throws -> DiskIOSnapshot {
        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        return try drivers.withLock { cache in
            if cache.handles.isEmpty || now - cache.readAt > Self.driversMaxAge {
                cache.handles = IOKitSupport.services(matchingClass: "IOBlockStorageDriver").map(IOObject.init)
                cache.readAt = now
            }
            var disks: DiskIOSnapshot = [:]
            for driver in cache.handles {
                guard let stats = IOKitSupport.property(driver.handle, "Statistics") as? [String: Any] else { continue }
                var id: UInt64 = 0
                guard IORegistryEntryGetRegistryEntryID(driver.handle, &id) == KERN_SUCCESS else { continue }
                // A driver that does not report both counters is left out: a missing counter is
                // not zero bytes, and a 0 next to a later real value would read as a burst.
                guard let read = (stats["Bytes (Read)"] as? NSNumber)?.uint64Value,
                      let written = (stats["Bytes (Write)"] as? NSNumber)?.uint64Value else { continue }
                disks[id] = DiskIOCounters(bytesRead: read, bytesWritten: written)
            }
            guard !disks.isEmpty else { throw SourceError("No disk reported read and write statistics") }
            return disks
        }
    }
}
