import Foundation
import IOKit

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

    /// The family name ("MacBook Pro"). The identifier no longer spells it out ("Mac15,6"),
    /// so this reads the product name from the device tree ("MacBook Pro (14-inch, Nov 2023)")
    /// and keeps the part before the parenthesis.
    static func modelName(for identifier: String) -> String {
        let product = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/product")
        if product != 0 {
            defer { IOObjectRelease(product) }
            if let data = IOKitSupport.property(product, "product-name") as? Data {
                let full = String(decoding: data.prefix { $0 != 0 }, as: UTF8.self)
                let family = full.split(separator: "(").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
                if !family.isEmpty { return family }
            }
        }
        let families = [("MacBookPro", "MacBook Pro"), ("MacBookAir", "MacBook Air"), ("Macmini", "Mac mini"),
                        ("MacStudio", "Mac Studio"), ("MacPro", "Mac Pro"), ("iMac", "iMac")]
        return families.first { identifier.hasPrefix($0.0) }?.1 ?? "Mac"
    }
}
