import CSightglassPrivate
import Foundation
import IOKit

/// `mach_host_self()` hands out a new send right on every call, so it is fetched once.
let hostPort: mach_port_t = mach_host_self()

enum Sysctl {
    static func string(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        if let end = buffer.firstIndex(of: 0) { buffer.removeSubrange(end...) }
        return String(decoding: buffer, as: UTF8.self)
    }

    /// A 4 or 8 byte integer.
    static func integer(_ name: String) -> Int64? {
        var value: Int64 = 0
        var size = MemoryLayout<Int64>.size
        guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return nil }
        return size == 4 ? Int64(Int32(truncatingIfNeeded: value)) : value
    }

    static func structure<T: BitwiseCopyable>(_ name: String, _ zero: T) -> T? {
        var value = zero
        var size = MemoryLayout<T>.size
        guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return nil }
        return value
    }
}

enum IOKitSupport {
    /// All services of a class. The caller releases each.
    static func services(matchingClass name: String) -> [io_service_t] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(name), &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var found: [io_service_t] = []
        while case let service = IOIteratorNext(iterator), service != 0 { found.append(service) }
        return found
    }

    static func property(_ entry: io_registry_entry_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    static func children(_ entry: io_registry_entry_t, plane: String) -> [io_registry_entry_t] {
        var iterator: io_iterator_t = 0
        guard IORegistryEntryGetChildIterator(entry, plane, &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var found: [io_registry_entry_t] = []
        while case let child = IOIteratorNext(iterator), child != 0 { found.append(child) }
        return found
    }
}

/// An IOKit object handle that is released when its owner goes away.
/// Safe to share: the handle is never mutated and IOKit property reads are thread-safe.
final class IOObject: @unchecked Sendable {
    let handle: io_object_t
    init(_ handle: io_object_t) { self.handle = handle }
    deinit { if handle != 0 { IOObjectRelease(handle) } }
}
