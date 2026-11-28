import Darwin
import Foundation
import SightglassEngine
import SystemConfiguration

/// The process that holds a tunnel interface open.
public struct TunnelOwner: Sendable, Codable, Equatable {
    public var pid: Int32
    public var processName: String
    public var executablePath: String?
}

/// A VPN configured in System Settings and its connection status.
public struct VPNService: Sendable, Codable, Equatable {
    public var serviceID: String
    public var name: String
    /// "connected", "connecting", "disconnecting", "disconnected", "invalid".
    public var status: String
}

/// What the tunnel decision is made from. Each part is read separately so tests can supply fixtures.
public struct TunnelInputs: Sendable, Equatable {
    public var routes: [Route]
    /// Up, point-to-point interfaces (from interface flags).
    public var pointToPointInterfaces: Set<String>
    /// The interface configd calls primary.
    public var primaryInterface: String?
    public var vpnServices: [VPNService]
    /// Tunnel interface → the process holding its control socket (only the user's own processes are readable).
    public var owners: [String: TunnelOwner]

    /// Creates inputs.
    public init(routes: [Route], pointToPointInterfaces: Set<String>, primaryInterface: String?,
                vpnServices: [VPNService] = [], owners: [String: TunnelOwner] = [:]) {
        self.routes = routes; self.pointToPointInterfaces = pointToPointInterfaces
        self.primaryInterface = primaryInterface; self.vpnServices = vpnServices; self.owners = owners
    }
}

/// The tunnel picture.
public struct TunnelState: Sendable, Codable, Equatable {
    /// A tunnel is carrying traffic, or is configured as connected.
    public var active: Bool
    /// The tunnel interface carrying the traffic.
    public var interface: String?
    /// Internet destinations sent through the tunnel, out of those tested.
    public var publicDestinationsThroughTunnel: Int
    public var publicDestinationsTested: Int
    /// Every tested internet destination goes through the tunnel.
    public var fullTunnel: Bool
    /// The tunnel only carries these networks (split tunnel).
    public var splitNetworks: [String]
    /// The connected VPN configuration's name, from System Settings.
    public var serviceName: String?
    public var owner: TunnelOwner?
    /// Why the decision was made, in plain words.
    public var evidence: [String]
}

/// Decides whether a VPN or tunnel is up from the routing table and the system network
/// configuration, never from interface names alone: every Mac has several idle `utun` interfaces.
public enum TunnelDetector {
    /// Internet addresses spread over the address space, used to ask "where would this go?".
    public static let publicProbes: [IPAddress] = [
        "1.1.1.1", "8.8.8.8", "9.9.9.9", "17.253.144.10", "23.0.0.1", "45.0.0.1", "64.0.0.1", "91.0.0.1",
        "104.16.0.1", "128.0.0.1", "151.101.1.1", "172.217.0.1", "185.0.0.1", "200.1.1.1", "216.58.0.1", "223.5.5.5",
        "2001:4860:4860::8888", "2606:4700:4700::1111", "2a00:1450::1",
    ].compactMap { IPAddress($0) }

    /// The decision. The result is labelled an estimate: it is a best guess from configuration.
    public static func detect(_ input: TunnelInputs) -> Reading<TunnelState> {
        var evidence: [String] = []
        var through: [String: Int] = [:]
        var tested = 0
        for probe in publicProbes {
            guard let route = RouteTable.bestRoute(for: probe, in: input.routes) else { continue }
            tested += 1
            if input.pointToPointInterfaces.contains(route.interface) {
                through[route.interface, default: 0] += 1
            }
        }
        let connected = input.vpnServices.filter { $0.status == "connected" }
        let best = through.max { a, b in a.value != b.value ? a.value < b.value : a.key > b.key }

        if let (interface, count) = best {
            let defaultRoute = input.routes.first { $0.isDefault && !$0.isInterfaceScoped && $0.family == .v4 }
            evidence.append("\(count) of \(tested) internet destinations route through \(interface)")
            if let defaultRoute, defaultRoute.interface != interface {
                evidence.append("the default route still names \(defaultRoute.interface); more specific routes send traffic to \(interface)")
            }
            if let primary = input.primaryInterface { evidence.append("configd primary interface: \(primary)") }
            let service = connected.count == 1 ? connected.first?.name : nil
            if let service { evidence.append("VPN \"\(service)\" is connected in System Settings") }
            let owner = input.owners[interface]
            if let owner { evidence.append("\(owner.processName) (pid \(owner.pid)) holds \(interface)'s control socket") }
            return .estimated(TunnelState(active: true, interface: interface, publicDestinationsThroughTunnel: count,
                                          publicDestinationsTested: tested, fullTunnel: count == tested, splitNetworks: [],
                                          serviceName: service, owner: owner, evidence: evidence))
        }

        // No internet destination goes through a tunnel. A split tunnel still routes some networks.
        let split = input.routes.filter { r in
            input.pointToPointInterfaces.contains(r.interface) && !r.isInterfaceScoped && r.isUp && !r.isDefault
                && r.destination.map { d in
                    d.scope != .linkLocal && d.scope != .multicast && d.scope != .loopback
                        && !(r.flags.contains("H") && r.gateway.hasPrefix("link#") == false && r.destination == IPAddress(r.gateway))
                } == true
        }
        if let interface = split.first?.interface {
            let nets = split.filter { $0.interface == interface }.map { "\($0.destination.map(String.init(describing:)) ?? "default")/\($0.prefixLength)" }
            evidence.append("\(interface) carries \(nets.count) specific networks; internet traffic does not use it")
            let service = connected.count == 1 ? connected.first?.name : nil
            return .estimated(TunnelState(active: true, interface: interface, publicDestinationsThroughTunnel: 0,
                                          publicDestinationsTested: tested, fullTunnel: false, splitNetworks: Array(nets.prefix(20)),
                                          serviceName: service, owner: input.owners[interface], evidence: evidence))
        }
        if let service = connected.first {
            evidence.append("VPN \"\(service.name)\" is connected in System Settings, but no route uses a tunnel")
            return .estimated(TunnelState(active: true, interface: nil, publicDestinationsThroughTunnel: 0,
                                          publicDestinationsTested: tested, fullTunnel: false, splitNetworks: [],
                                          serviceName: service.name, owner: nil, evidence: evidence))
        }
        evidence.append(tested == 0 ? "no route to the internet" : "no internet destination routes through a tunnel")
        if !input.pointToPointInterfaces.isEmpty {
            evidence.append("\(input.pointToPointInterfaces.count) tunnel interfaces exist but carry no ordinary routes")
        }
        return .estimated(TunnelState(active: false, interface: nil, publicDestinationsThroughTunnel: 0,
                                      publicDestinationsTested: tested, fullTunnel: false, splitNetworks: [],
                                      serviceName: nil, owner: nil, evidence: evidence))
    }

    /// Reads every input from this Mac.
    public static func currentInputs() -> TunnelInputs {
        let flags = InterfaceFlags.all()
        let p2p = Set(flags.filter { $0.value & UInt32(IFF_POINTOPOINT) != 0 && $0.value & UInt32(IFF_UP) != 0 }.keys)
        return TunnelInputs(routes: RouteTable.current(), pointToPointInterfaces: p2p,
                            primaryInterface: LinkReader.primaryInterface(), vpnServices: vpnServices(),
                            owners: tunnelOwners())
    }

    /// VPN services in the current network set and their status (`scutil --nc list`).
    public static func vpnServices() -> [VPNService] {
        guard let prefs = SCPreferencesCreate(nil, "sightglass" as CFString, nil),
              let set = SCNetworkSetCopyCurrent(prefs),
              let services = SCNetworkSetCopyServices(set) as? [SCNetworkService] else { return [] }
        var out: [VPNService] = []
        for service in services {
            guard let interface = SCNetworkServiceGetInterface(service),
                  let type = SCNetworkInterfaceGetInterfaceType(interface) as String?,
                  ["VPN", kSCNetworkInterfaceTypeIPSec as String,
                   kSCNetworkInterfaceTypePPP as String, kSCNetworkInterfaceTypeL2TP as String].contains(type),
                  let id = SCNetworkServiceGetServiceID(service) as String? else { continue }
            let name = SCNetworkServiceGetName(service) as String? ?? id
            var status = "invalid"
            if let connection = SCNetworkConnectionCreateWithServiceID(nil, id as CFString, nil, nil) {
                switch SCNetworkConnectionGetStatus(connection) {
                case .connected: status = "connected"
                case .connecting: status = "connecting"
                case .disconnecting: status = "disconnecting"
                case .disconnected: status = "disconnected"
                default: status = "invalid"
                }
            }
            out.append(VPNService(serviceID: id, name: name, status: status))
        }
        return out.sorted { $0.name < $1.name }
    }

    /// Which of the user's processes hold a `utun` control socket, and for which interface.
    /// The kernel names the unit one higher than the interface number (unit 8 is utun7).
    public static func tunnelOwners() -> [String: TunnelOwner] {
        let wanted = Int(proc_listallpids(nil, 0))
        var pids = [pid_t](repeating: 0, count: wanted + 256)
        let listed = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.stride)))
        guard listed > 0 else { return [:] }
        var owners: [String: TunnelOwner] = [:]
        var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: 512)
        let stride = MemoryLayout<proc_fdinfo>.stride
        for i in 0..<listed where pids[i] > 0 {
            let pid = pids[i]
            let needed = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
            guard needed > 0 else { continue }
            if Int(needed) / stride > fds.count { fds = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(needed) / stride + 64) }
            let got = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &fds, Int32(fds.count * stride))
            guard got > 0 else { continue }
            var info = socket_fdinfo()
            let size = Int32(MemoryLayout<socket_fdinfo>.size)
            for f in 0..<(Int(got) / stride) where fds[f].proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) {
                guard proc_pidfdinfo(pid, fds[f].proc_fd, PROC_PIDFDSOCKETINFO, &info, size) == size,
                      info.psi.soi_kind == Int32(SOCKINFO_KERN_CTL) else { continue }
                let control = info.psi.soi_proto.pri_kern_ctl
                let name = withUnsafeBytes(of: control.kcsi_name) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
                guard name == "com.apple.net.utun_control", control.kcsi_unit > 0 else { continue }
                let interface = "utun\(control.kcsi_unit - 1)"
                owners[interface] = TunnelOwner(pid: pid, processName: processName(pid), executablePath: executablePath(pid))
            }
        }
        return owners
    }

    static func processName(_ pid: pid_t) -> String {
        var buffer = [CChar](repeating: 0, count: 2 * Int(MAXCOMLEN) + 1)
        let length = proc_name(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return "pid \(pid)" }
        return String(decoding: buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    static func executablePath(_ pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(decoding: buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
}
