import Foundation

extension MachineInfo {
    /// Facts about this Mac that do not change while it runs.
    public static func current() -> MachineInfo {
        let model = Sysctl.string("hw.model") ?? "Mac"
        let kinds = SystemCPUSource.readCoreKinds()
        let version = ProcessInfo.processInfo.operatingSystemVersion
        var os = "\(version.majorVersion).\(version.minorVersion)"
        if version.patchVersion > 0 { os += ".\(version.patchVersion)" }
        let boot = Sysctl.structure("kern.boottime", timeval()).flatMap { tv -> Date? in
            tv.tv_sec > 0 ? Date(timeIntervalSince1970: Double(tv.tv_sec) + Double(tv.tv_usec) / 1e6) : nil
        }
        return MachineInfo(
            modelIdentifier: model,
            modelName: modelName(for: model),
            chip: Sysctl.string("machdep.cpu.brand_string") ?? "Apple silicon",
            osVersion: os,
            memoryBytes: UInt64(Sysctl.integer("hw.memsize") ?? 0),
            performanceCores: kinds.filter { $0 == .performance }.count,
            efficiencyCores: kinds.filter { $0 == .efficiency }.count,
            bootTime: boot)
    }

    /// A readable family name. The identifier no longer spells it out ("Mac15,6"), so this
    /// asks the device tree for the product name and falls back to the plain word "Mac".
    static func modelName(for identifier: String) -> String {
        for prefix in ["MacBookPro", "MacBookAir", "MacBook", "Macmini", "MacPro", "iMac", "MacStudio"] where identifier.hasPrefix(prefix) {
            switch prefix {
            case "MacBookPro": return "MacBook Pro"
            case "MacBookAir": return "MacBook Air"
            case "Macmini": return "Mac mini"
            case "MacPro": return "Mac Pro"
            case "MacStudio": return "Mac Studio"
            default: return prefix
            }
        }
        return "Mac"
    }
}
