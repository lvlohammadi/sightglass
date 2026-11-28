import CPrivate
import Foundation
import IOKit

func fourCC(_ s: String) -> UInt32 {
    s.utf8.reduce(0) { ($0 << 8) | UInt32($1) }
}

func fourCCString(_ v: UInt32) -> String {
    let bytes = [UInt8(v >> 24), UInt8((v >> 16) & 0xff), UInt8((v >> 8) & 0xff), UInt8(v & 0xff)]
    return String(decoding: bytes.map { $0 >= 32 && $0 < 127 ? $0 : UInt8(ascii: "?") }, as: UTF8.self)
}

struct SMCValue {
    let key: String
    let type: String
    let size: Int
    let bytes: [UInt8]

    /// Decoded number. Apple Silicon: `flt ` is LITTLE endian; ui8/ui16/ui32 are also little endian
    /// here except where noted in FINDINGS.md.
    var number: Double? {
        switch type {
        case "flt ":
            guard size == 4 else { return nil }
            let bits = UInt32(bytes[0]) | UInt32(bytes[1]) << 8 | UInt32(bytes[2]) << 16 | UInt32(bytes[3]) << 24
            return Double(Float(bitPattern: bits))
        case "ioft":
            guard size == 8 else { return nil }
            var bits: UInt64 = 0
            for i in 0..<8 { bits |= UInt64(bytes[i]) << (8 * UInt64(i)) }
            return Double(bits) / 65536.0
        case "fpe2":
            guard size == 2 else { return nil }
            return Double(UInt16(bytes[0]) << 8 | UInt16(bytes[1])) / 4.0
        case "sp78":
            guard size == 2 else { return nil }
            return Double(Int16(bitPattern: UInt16(bytes[0]) << 8 | UInt16(bytes[1]))) / 256.0
        case "ui8 ", "flag":
            return size >= 1 ? Double(bytes[0]) : nil
        case "si8 ":
            return size >= 1 ? Double(Int8(bitPattern: bytes[0])) : nil
        case "ui16":
            return size == 2 ? Double(UInt16(bytes[0]) | UInt16(bytes[1]) << 8) : nil
        case "si16":
            return size == 2 ? Double(Int16(bitPattern: UInt16(bytes[0]) | UInt16(bytes[1]) << 8)) : nil
        case "ui32":
            guard size == 4 else { return nil }
            return Double(UInt32(bytes[0]) | UInt32(bytes[1]) << 8 | UInt32(bytes[2]) << 16 | UInt32(bytes[3]) << 24)
        default:
            return nil
        }
    }

    var hex: String { bytes.prefix(size).map { String(format: "%02x", $0) }.joined() }
}

final class SMC {
    private(set) var connection: io_connect_t = 0
    private var infoCache: [UInt32: SMCKeyInfoData] = [:]
    var lastError = ""

    init?() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else {
            lastError = "no AppleSMC service"
            return nil
        }
        defer { IOObjectRelease(service) }
        let kr = IOServiceOpen(service, sg_mach_task_self(), 0, &connection)
        guard kr == KERN_SUCCESS else {
            print("  IOServiceOpen(AppleSMC) failed: \(machError(kr))")
            return nil
        }
    }

    deinit { if connection != 0 { IOServiceClose(connection) } }

    /// Selector 2 = kSMCHandleYPCEvent, struct in / struct out, both 80 bytes.
    private func call(_ input: inout SMCParamStruct) -> SMCParamStruct? {
        var output = SMCParamStruct()
        var outSize = MemoryLayout<SMCParamStruct>.stride
        let kr = IOConnectCallStructMethod(connection, 2, &input, MemoryLayout<SMCParamStruct>.stride, &output, &outSize)
        guard kr == KERN_SUCCESS else {
            lastError = "IOConnectCallStructMethod \(machError(kr))"
            return nil
        }
        guard output.result == 0 else {
            lastError = "SMC result \(output.result)" // 132 = key not found, 133 = not readable ...
            return nil
        }
        return output
    }

    func keyInfo(_ key: UInt32) -> SMCKeyInfoData? {
        if let c = infoCache[key] { return c }
        var input = SMCParamStruct()
        input.key = key
        input.data8 = 9 // kSMCGetKeyInfo
        guard let out = call(&input) else { return nil }
        infoCache[key] = out.keyInfo
        return out.keyInfo
    }

    func read(_ keyString: String) -> SMCValue? {
        let key = fourCC(keyString)
        guard let info = keyInfo(key) else { return nil }
        var input = SMCParamStruct()
        input.key = key
        input.keyInfo.dataSize = info.dataSize
        input.data8 = 5 // kSMCReadKey
        guard let out = call(&input) else { return nil }
        let bytes = withUnsafeBytes(of: out.bytes) { Array($0) }
        return SMCValue(key: keyString, type: fourCCString(info.dataType), size: Int(info.dataSize), bytes: bytes)
    }

    func key(atIndex index: UInt32) -> String? {
        var input = SMCParamStruct()
        input.data8 = 8 // kSMCGetKeyFromIndex
        input.data32 = index
        guard let out = call(&input) else { return nil }
        return fourCCString(out.key)
    }

    func allKeys() -> [String] {
        guard let count = keyCount() else { return [] }
        return (0..<UInt32(count)).compactMap { key(atIndex: $0) }
    }

    /// Every readable `flt ` key with the given first letter → value.
    func floatKeys(prefix: String) -> [String] {
        allKeys().filter { $0.hasPrefix(prefix) }.filter { read($0)?.type == "flt " }
    }

    /// `#KEY` is ui32 BIG endian (verified by enumerating up to it).
    func keyCount() -> Int? {
        guard let v = read("#KEY"), v.size == 4 else { return nil }
        return Int(UInt32(v.bytes[0]) << 24 | UInt32(v.bytes[1]) << 16 | UInt32(v.bytes[2]) << 8 | UInt32(v.bytes[3]))
    }
}

func probeSMC() {
    section("6b. SMC (fans, temperatures, power)")
    guard let smc = SMC() else {
        unavailable("AppleSMC", "service not found or IOServiceOpen refused")
        return
    }
    print("  IOServiceOpen(AppleSMC) OK without root, connection=\(smc.connection)")

    guard let count = smc.keyCount() else {
        unavailable("#KEY", smc.lastError)
        return
    }
    if let raw = smc.read("#KEY") { print("  #KEY raw=\(raw.hex) type='\(raw.type)' → \(count) keys (big endian)") }

    for k in ["FNum", "F0Ac", "F0Mn", "F0Mx", "F0Tg", "F0Md", "F1Ac", "F1Mn", "F1Mx", "F1Tg"] {
        if let v = smc.read(k) {
            print("  \(k): type='\(v.type)' size=\(v.size) raw=\(v.hex) → \(v.number.map { String(format: "%.1f", $0) } ?? "?")")
        } else {
            print("  \(k): UNAVAILABLE (\(smc.lastError))")
        }
    }
    for k in ["Tp01", "Tp05", "Tp09", "Tp0D", "Tf04", "Tf09", "TB0T", "TB1T", "TB2T", "Tg0f", "Tg0j", "Tg05", "TW0P", "Ts0P", "Ts1P", "TaLP", "TaRF", "TH0x", "Tm02", "TPD0"] {
        if let v = smc.read(k) {
            print("  \(k): type='\(v.type)' size=\(v.size) raw=\(v.hex) → \(v.number.map { String(format: "%.2f", $0) } ?? "?")")
        } else {
            print("  \(k): absent (\(smc.lastError))")
        }
    }
    for k in ["PSTR", "PDTR", "PPBR", "PHPC", "PDBR", "PZC0", "PMVC", "PBLR", "B0AV", "B0AC", "B0CT", "BNCB", "CHCC"] {
        if let v = smc.read(k) {
            print("  \(k): type='\(v.type)' size=\(v.size) raw=\(v.hex) → \(v.number.map { String(format: "%.3f", $0) } ?? "?")")
        } else {
            print("  \(k): absent (\(smc.lastError))")
        }
    }

    // Enumerate every key, keep T* keys.
    var allKeys: [String] = []
    allKeys.reserveCapacity(count)
    let clock = ContinuousClock()
    let t0 = clock.now
    for i in 0..<UInt32(count) {
        if let k = smc.key(atIndex: i) { allKeys.append(k) }
    }
    print(String(format: "  enumerated %d keys by index in %.1f ms", allKeys.count, durationUs(clock.now - t0) / 1000))
    let byPrefix = Dictionary(grouping: allKeys) { String($0.prefix(1)) }
    print("  keys by first letter: " + byPrefix.keys.sorted().map { "\($0):\(byPrefix[$0]!.count)" }.joined(separator: " "))

    let tKeys = allKeys.filter { $0.hasPrefix("T") }
    var plausible: [(String, String, Double)] = []
    var implausible = 0, unreadable = 0
    var types: [String: Int] = [:]
    for k in tKeys {
        guard let v = smc.read(k) else {
            unreadable += 1
            continue
        }
        types[v.type, default: 0] += 1
        if let n = v.number, v.type == "flt ", n > 10, n < 120 { plausible.append((k, v.type, n)) } else { implausible += 1 }
    }
    print("  T* keys: \(tKeys.count) total, types \(types), plausible (flt, 10–120 °C): \(plausible.count), other/zero: \(implausible), unreadable: \(unreadable)")
    let byGroup = Dictionary(grouping: plausible) { String($0.0.prefix(2)) }
    for g in byGroup.keys.sorted() {
        let items = byGroup[g]!
        print("    \(g)* (\(items.count)): " + items.map { String(format: "%@=%.1f", $0.0, $0.2) }.joined(separator: " "))
    }

    // Fan keys and power keys present.
    let fKeys = allKeys.filter { $0.hasPrefix("F") }
    print("  F* keys (\(fKeys.count)): " + fKeys.map { k in
        if let v = smc.read(k), let n = v.number { return String(format: "%@(%@)=%.1f", k, v.type, n) }
        return "\(k)(?)"
    }.joined(separator: " "))
    let pKeys = allKeys.filter { $0.hasPrefix("P") }
    var pLine: [String] = []
    for k in pKeys {
        if let v = smc.read(k), v.type == "flt ", let n = v.number, n.magnitude > 0.01 { pLine.append(String(format: "%@=%.2f", k, n)) }
    }
    print("  P* keys: \(pKeys.count) total; non-zero flt: " + pLine.joined(separator: " "))

    // Do the values move?
    var series: [String] = []
    for _ in 0..<5 {
        let parts = ["PSTR", "PDTR", "PPBR", "F0Ac", "Tp01", "TB0T"].map { k in
            String(format: "%@=%.2f", k, smc.read(k)?.number ?? .nan)
        }
        series.append(parts.joined(separator: " "))
        usleep(1_000_000)
    }
    print("  once a second:")
    series.forEach { print("    \($0)") }

    bench("SMC read one key (key info cached)") { _ = smc.read("F0Ac") }
    let sampleKeys = plausible.prefix(20).map(\.0)
    if !sampleKeys.isEmpty {
        bench("SMC read \(sampleKeys.count) temperature keys") { for k in sampleKeys { _ = smc.read(k) } }
    }
    bench("SMC open + close connection (one-off)", iterations: 200) { _ = SMC() }
}
