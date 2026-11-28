import Foundation
import IOKit

/// First service matching an IOKit class name. Caller releases with IOObjectRelease.
func ioService(matchingClass cls: String) -> io_service_t {
    IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching(cls))
}

/// All services matching an IOKit class name. Caller releases each.
func ioServices(matchingClass cls: String) -> [io_service_t] {
    var iter: io_iterator_t = 0
    guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(cls), &iter) == KERN_SUCCESS else { return [] }
    defer { IOObjectRelease(iter) }
    var out: [io_service_t] = []
    while case let s = IOIteratorNext(iter), s != 0 { out.append(s) }
    return out
}

/// One property (allocates one CF object graph for that key only).
func ioProperty(_ entry: io_registry_entry_t, _ key: String) -> Any? {
    IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
}

/// The whole property table (allocates everything; can be large).
func ioProperties(_ entry: io_registry_entry_t) -> [String: Any]? {
    var props: Unmanaged<CFMutableDictionary>?
    guard IORegistryEntryCreateCFProperties(entry, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS else { return nil }
    return props?.takeRetainedValue() as? [String: Any]
}

func ioName(_ entry: io_registry_entry_t) -> String {
    var buf = [CChar](repeating: 0, count: 128)
    IORegistryEntryGetName(entry, &buf)
    return String(decoding: buf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
}

func ioClassName(_ entry: io_registry_entry_t) -> String {
    var buf = [CChar](repeating: 0, count: 128)
    IOObjectGetClass(entry, &buf)
    return String(decoding: buf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
}

/// Children of an entry in a plane ("IOService", "IODeviceTree"). Caller releases each.
func ioChildren(_ entry: io_registry_entry_t, plane: String) -> [io_registry_entry_t] {
    var iter: io_iterator_t = 0
    guard IORegistryEntryGetChildIterator(entry, plane, &iter) == KERN_SUCCESS else { return [] }
    defer { IOObjectRelease(iter) }
    var out: [io_registry_entry_t] = []
    while case let s = IOIteratorNext(iter), s != 0 { out.append(s) }
    return out
}

/// Signed value of an NSNumber that IOKit serialised as an unsigned 64-bit two's complement.
func signed(_ any: Any?) -> Int64? {
    (any as? NSNumber)?.int64Value
}
