import CSightglassPrivate
import Foundation
import IOKit
import Synchronization

/// Read-only access to the System Management Controller.
///
/// Only two commands are ever sent: "key info" (9) and "read key" (5), plus
/// "key at index" (8) once to list the keys. Nothing here can write a value,
/// so no fan or power setting can be changed through it.
final class SMCReader: Sendable {
    private struct State: @unchecked Sendable {
        // An io_connect_t and plain values; only touched while the mutex is held.
        var connection: io_connect_t = 0
        var opened = false
        var keyInfo: [UInt32: SMCKeyInfoData] = [:]
        var keys: [String]?
    }

    private let state = Mutex(State())

    /// One shared connection per process.
    static let shared = SMCReader()

    deinit {
        state.withLock { if $0.connection != 0 { IOServiceClose($0.connection) } }
    }

    var isAvailable: Bool { state.withLock { open(&$0) } }

    /// A numeric key, decoded from its declared type. Nil when absent or not a number.
    func number(_ key: String) -> Double? {
        state.withLock { state in
            guard open(&state) else { return nil }
            return read(key, &state)
        }
    }

    /// Several keys under one lock.
    func numbers(_ keys: [String]) -> [String: Double] {
        state.withLock { state in
            guard open(&state) else { return [:] }
            var values: [String: Double] = [:]
            for key in keys { if let v = read(key, &state) { values[key] = v } }
            return values
        }
    }

    /// Every key the controller lists (about 2,400 on an M3 Pro, 18 ms to enumerate). Cached.
    func allKeys() -> [String] {
        state.withLock { state in
            guard open(&state) else { return [] }
            if let keys = state.keys { return keys }
            var keys: [String] = []
            // The key count is four bytes; a controller that declares it shorter lists no keys.
            if let b = rawBytes("#KEY", &state), b.count >= 4 {
                let count = Int(UInt32(b[0]) << 24 | UInt32(b[1]) << 16 | UInt32(b[2]) << 8 | UInt32(b[3]))
                keys.reserveCapacity(count)
                for index in 0..<min(count, 10_000) {
                    var input = SMCParamStruct()
                    input.data8 = 8
                    input.data32 = UInt32(index)
                    guard let output = call(&input, &state) else { continue }
                    keys.append(Self.string(output.key))
                }
            }
            state.keys = keys
            return keys
        }
    }

    // MARK: Internals

    private func open(_ state: inout State) -> Bool {
        if state.opened { return state.connection != 0 }
        state.opened = true
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return false }
        defer { IOObjectRelease(service) }
        var connection: io_connect_t = 0
        guard IOServiceOpen(service, sg_mach_task_self(), 0, &connection) == KERN_SUCCESS else { return false }
        state.connection = connection
        return true
    }

    private func call(_ input: inout SMCParamStruct, _ state: inout State) -> SMCParamStruct? {
        var output = SMCParamStruct()
        var size = MemoryLayout<SMCParamStruct>.stride
        guard IOConnectCallStructMethod(state.connection, 2, &input, MemoryLayout<SMCParamStruct>.stride, &output, &size) == KERN_SUCCESS,
              output.result == 0 else { return nil }
        return output
    }

    private func info(_ code: UInt32, _ state: inout State) -> SMCKeyInfoData? {
        if let cached = state.keyInfo[code] { return cached }
        var query = SMCParamStruct()
        query.key = code
        query.data8 = 9
        guard let answer = call(&query, &state) else { return nil }
        state.keyInfo[code] = answer.keyInfo
        return answer.keyInfo
    }

    private func rawBytes(_ key: String, _ state: inout State) -> [UInt8]? {
        let code = Self.code(key)
        guard let info = info(code, &state) else { return nil }
        var input = SMCParamStruct()
        input.key = code
        input.keyInfo.dataSize = info.dataSize
        input.data8 = 5
        guard let output = call(&input, &state) else { return nil }
        return withUnsafeBytes(of: output.bytes) { Array($0.prefix(Int(min(info.dataSize, 32)))) }
    }

    private func read(_ key: String, _ state: inout State) -> Double? {
        let code = Self.code(key)
        guard let info = info(code, &state), let bytes = rawBytes(key, &state) else { return nil }
        let type = Self.string(info.dataType)
        switch (type, bytes.count) {
        case ("flt ", 4):     // little endian on Apple silicon
            let bits = UInt32(bytes[0]) | UInt32(bytes[1]) << 8 | UInt32(bytes[2]) << 16 | UInt32(bytes[3]) << 24
            let value = Double(Float(bitPattern: bits))
            return value.isFinite ? value : nil
        case ("ui8 ", 1...), ("flag", 1...):
            return Double(bytes[0])
        case ("ui16", 2):
            return Double(UInt16(bytes[0]) | UInt16(bytes[1]) << 8)
        case ("fpe2", 2):
            return Double(UInt16(bytes[0]) << 8 | UInt16(bytes[1])) / 4
        default:
            return nil
        }
    }

    static func code(_ key: String) -> UInt32 { key.utf8.prefix(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) } }

    static func string(_ code: UInt32) -> String {
        String(decoding: [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: code >> $0) }, as: UTF8.self)
    }
}
