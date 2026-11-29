import CoreServices
import Foundation
import Synchronization

/// What the file-system event log says changed since a point in time.
public struct FileEventChanges: Sendable, Equatable {
    /// False when the log could not be read in time (for example on a volume without an event log).
    public var available: Bool
    /// Directories in which something changed, canonical where macOS reports them so.
    public var changedPaths: [String]
    /// Directories macOS says must be rescanned in full (events were coalesced or dropped).
    public var mustRescanPaths: [String]
    /// True when events were lost or the event ids wrapped, so nothing can be trusted.
    public var everythingChanged: Bool

    /// True when `root` (canonical) or anything below it changed.
    public func touches(_ root: String) -> Bool {
        if !available || everythingChanged { return true }
        let changedInside = changedPaths.contains { ScanRoots.isInside(Self.trim($0), root) }
        let rescanAbove = mustRescanPaths.contains {
            let p = Self.trim($0)
            return ScanRoots.isInside(p, root) || ScanRoots.isInside(root, p)
        }
        return changedInside || rescanAbove
    }

    private static func trim(_ path: String) -> String {
        path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }
}

/// Reads the macOS file-system event log (FSEvents) back from a stored event id. Used to decide
/// which cached roots changed while Sightglass was not watching, without walking them.
public enum FileEventHistory {
    /// The id of the most recent event on this Mac. Store it before a walk starts.
    public static func currentEventID() -> UInt64 {
        UInt64(FSEventsGetCurrentEventId())
    }

    /// Replays the event log since `eventID` for `paths` and returns what changed.
    /// - Parameter timeout: How long to wait for the replay to finish before reporting the log unavailable.
    public static func changes(since eventID: UInt64, under paths: [String], timeout: Double = 3) -> FileEventChanges {
        guard !paths.isEmpty else {
            return FileEventChanges(available: true, changedPaths: [], mustRescanPaths: [], everythingChanged: false)
        }
        let collector = Collector()
        let queue = DispatchQueue(label: "sightglass.packages.fsevents")
        var context = FSEventStreamContext(
            version: 0, info: Unmanaged.passUnretained(collector).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, eventPaths, eventFlags, _ in
            guard let info else { return }
            let collector = Unmanaged<Collector>.fromOpaque(info).takeUnretainedValue()
            let array = Unmanaged<CFArray>.fromOpaque(eventPaths).takeUnretainedValue()
            let paths = (array as NSArray as? [String]) ?? []
            for i in 0..<count {
                collector.add(path: i < paths.count ? paths[i] : "", flags: eventFlags[i])
            }
        }
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagNoDefer)
        guard let stream = FSEventStreamCreate(
            kCFAllocatorDefault, callback, &context, paths as CFArray,
            FSEventStreamEventId(eventID), 0, flags)
        else {
            return FileEventChanges(available: false, changedPaths: [], mustRescanPaths: [], everythingChanged: true)
        }
        FSEventStreamSetDispatchQueue(stream, queue)
        guard FSEventStreamStart(stream) else {
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            return FileEventChanges(available: false, changedPaths: [], mustRescanPaths: [], everythingChanged: true)
        }
        let finished = collector.done.wait(timeout: .now() + timeout) == .success
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        return collector.result(available: finished)
    }

    private final class Collector: Sendable {
        let done = DispatchSemaphore(value: 0)
        private let state = Mutex<(changed: [String], rescan: [String], everything: Bool, finished: Bool)>(([], [], false, false))

        func add(path: String, flags: FSEventStreamEventFlags) {
            let f = Int(flags)
            if f & kFSEventStreamEventFlagHistoryDone != 0 {
                let first = state.withLock { s -> Bool in
                    defer { s.finished = true }
                    return !s.finished
                }
                if first { done.signal() }
                return
            }
            let lost = kFSEventStreamEventFlagUserDropped | kFSEventStreamEventFlagKernelDropped
                | kFSEventStreamEventFlagEventIdsWrapped | kFSEventStreamEventFlagRootChanged
            state.withLock { s in
                if f & lost != 0 { s.everything = true }
                if f & kFSEventStreamEventFlagMustScanSubDirs != 0 { s.rescan.append(path) } else { s.changed.append(path) }
            }
        }

        func result(available: Bool) -> FileEventChanges {
            state.withLock { s in
                FileEventChanges(available: available, changedPaths: s.changed, mustRescanPaths: s.rescan,
                                 everythingChanged: s.everything)
            }
        }
    }
}
