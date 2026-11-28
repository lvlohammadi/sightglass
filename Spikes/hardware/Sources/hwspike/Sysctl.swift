import Darwin

/// String sysctl (e.g. machdep.cpu.brand_string).
func sysctlString(_ name: String) -> String? {
    var size = 0
    guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
    var buf = [UInt8](repeating: 0, count: size)
    guard sysctlbyname(name, &buf, &size, nil, 0) == 0 else { return nil }
    if let nul = buf.firstIndex(of: 0) { buf.removeSubrange(nul...) }
    return String(decoding: buf, as: UTF8.self)
}

/// Integer sysctl of 4 or 8 bytes (little endian, zero extended).
func sysctlInt(_ name: String) -> Int64? {
    var value: Int64 = 0
    var size = MemoryLayout<Int64>.size
    guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return nil }
    if size == 4 { return Int64(Int32(truncatingIfNeeded: value)) }
    return value
}

/// Fixed-layout struct sysctl (timeval, xsw_usage ...).
func sysctlStruct<T: BitwiseCopyable>(_ name: String, _ zero: T) -> T? {
    var value = zero
    var size = MemoryLayout<T>.size
    guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return nil }
    return value
}

func errnoString() -> String { "errno \(errno) (\(String(cString: strerror(errno))))" }
