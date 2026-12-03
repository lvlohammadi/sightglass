import Foundation
import Synchronization

/// Where a host name for an address came from. Only sources on this Mac; nothing is looked up
/// over the network, and reverse DNS is never used.
public enum NameSource: String, Sendable, Codable {
    /// The statistics interface reported the name for this flow. (Not available to an
    /// unprivileged process on macOS 27; kept for a privileged source.)
    case flowReported
    /// Sightglass itself resolved this name and got this exact address, on this Mac.
    case observedOnThisMac
    /// An entry in /etc/hosts.
    case hostsFile
}

/// What an address is to this Mac, from the network configuration. Facts, not guesses, except
/// `tunnelServer` (inferred from the tunnel owner's own flows).
public enum SiteRole: String, Sendable, Codable {
    case thisMac, router, dnsServer, localNetwork, linkLocal, multicast
    /// The far end of the tunnel provider's own connection.
    case tunnelServer
    /// A stand-in address handed out by a proxy or tunnel app (198.18.0.0/15 through a tunnel).
    /// The real host is known only to that app.
    case proxyAssigned
    /// Not connected to a remote address (a bound UDP socket).
    case unconnected
}

/// One remote site as shown to the user.
public struct Site: Hashable, Sendable, Codable, Identifiable {
    /// Grouping key. Sites with the same key are one row.
    public var key: String
    /// What to show: a host name when one is known, else the address.
    public var label: String
    /// The host name, full, when known.
    public var hostName: String?
    /// The address, when the site is a single address.
    public var address: IPAddress?
    public var nameSource: NameSource?
    public var role: SiteRole?
    /// True when the label is derived (a registrable-domain group, or an inferred role).
    public var isEstimated: Bool
    public var id: String { key }

    /// Creates a site.
    public init(key: String, label: String, hostName: String?, address: IPAddress?, nameSource: NameSource?,
                role: SiteRole?, isEstimated: Bool) {
        self.key = key; self.label = label; self.hostName = hostName; self.address = address
        self.nameSource = nameSource; self.role = role; self.isEstimated = isEstimated
    }

    /// The placeholder used where site history is off or has expired.
    public static let notRecorded = Site(key: "not-recorded", label: "Site not recorded", hostName: nil, address: nil,
                                         nameSource: nil, role: nil, isEstimated: false)

    /// Where the bytes of other accounts' processes go: the helper counts their bytes per
    /// process and interface but does not read whom they talked to.
    public static let otherAccount = Site(key: "other-account", label: "Sites not read for other accounts", hostName: nil,
                                          address: nil, nameSource: nil, role: nil, isEstimated: false)
}

/// Host names seen for exact addresses on this Mac.
public final class NameBook: Sendable {
    private let names = Mutex<[IPAddress: (name: String, source: NameSource)]>([:])

    /// An empty book.
    public init() {}

    /// Remembers that `name` resolved to `address` here. A flow-reported name beats an observed
    /// one, which beats the hosts file. Within the hosts file the first line for an address
    /// names it, as the system's own lookup of an address does.
    public func record(_ name: String, for address: IPAddress, source: NameSource) {
        let cleaned = name.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        guard !cleaned.isEmpty else { return }
        names.withLock { book in
            if let existing = book[address.unmapped], Self.rank(existing.source) > Self.rank(source) { return }
            if let existing = book[address.unmapped], existing.source == .hostsFile, source == .hostsFile { return }
            book[address.unmapped] = (cleaned, source)
        }
    }

    /// The name recorded for an address, if any.
    public func name(for address: IPAddress) -> (name: String, source: NameSource)? {
        names.withLock { $0[address.unmapped] }
    }

    /// Forgets every name.
    public func clear() { names.withLock { $0.removeAll() } }

    /// Number of addresses with a name.
    public var count: Int { names.withLock { $0.count } }

    /// Reads /etc/hosts-format text. Comment and loopback-only lines are kept as written.
    public func loadHosts(_ text: String) {
        for line in text.split(whereSeparator: \.isNewline) {
            let content = line.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
            let fields = content.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard fields.count >= 2, let address = IPAddress(String(fields[0])) else { continue }
            record(String(fields[1]), for: address, source: .hostsFile)
        }
    }

    private static func rank(_ source: NameSource) -> Int {
        switch source {
        case .flowReported: 3
        case .observedOnThisMac: 2
        case .hostsFile: 1
        }
    }
}

/// Addresses with a known role on this Mac's network.
public struct NetworkRoles: Sendable, Equatable {
    public var localAddresses: Set<IPAddress> = []
    public var routers: Set<IPAddress> = []
    public var dnsServers: Set<IPAddress> = []
    public var tunnelServers: Set<IPAddress> = []
    /// Interfaces judged to be tunnels carrying traffic.
    public var tunnelInterfaces: Set<String> = []

    /// Creates a role table.
    public init(localAddresses: Set<IPAddress> = [], routers: Set<IPAddress> = [], dnsServers: Set<IPAddress> = [],
                tunnelServers: Set<IPAddress> = [], tunnelInterfaces: Set<String> = []) {
        self.localAddresses = localAddresses; self.routers = routers; self.dnsServers = dnsServers
        self.tunnelServers = tunnelServers; self.tunnelInterfaces = tunnelInterfaces
    }
}

/// Decides which site a flow belongs to.
public struct SiteResolver: Sendable {
    public var names: NameBook
    public var roles: NetworkRoles

    /// Creates a resolver.
    public init(names: NameBook, roles: NetworkRoles = NetworkRoles()) {
        self.names = names; self.roles = roles
    }

    /// The site at the remote end of a flow.
    public func site(for flow: FlowMetadata) -> Site {
        guard let raw = flow.remote.address, !raw.isUnspecified else {
            return Site(key: "unconnected", label: "Not connected (listening or bound)", hostName: nil, address: nil,
                        nameSource: nil, role: .unconnected, isEstimated: false)
        }
        let address = raw.unmapped
        let role = role(of: address, interface: flow.interfaceName)
        if let known = names.name(for: address) {
            return Site(key: "name:\(known.name)", label: known.name, hostName: known.name, address: address,
                        nameSource: known.source, role: role, isEstimated: false)
        }
        let label: String
        switch role {
        case .proxyAssigned?: label = "\(address) (stand-in address from the tunnel app)"
        case .router?: label = "\(address) (router)"
        case .dnsServer?: label = "\(address) (DNS server)"
        case .thisMac?: label = "\(address) (this Mac)"
        case .tunnelServer?: label = "\(address) (tunnel server)"
        default: label = address.description
        }
        return Site(key: "addr:\(address)", label: label, hostName: nil, address: address, nameSource: nil,
                    role: role, isEstimated: role == .tunnelServer)
    }

    func role(of address: IPAddress, interface: String?) -> SiteRole? {
        if roles.localAddresses.contains(address) || address.scope == .loopback { return .thisMac }
        if roles.routers.contains(address) { return .router }
        if roles.dnsServers.contains(address) { return .dnsServer }
        if roles.tunnelServers.contains(address) { return .tunnelServer }
        switch address.scope {
        case .benchmarkRange where interface.map { roles.tunnelInterfaces.contains($0) } ?? false: return .proxyAssigned
        case .privateNetwork, .sharedCGNAT: return .localNetwork
        case .linkLocal: return .linkLocal
        case .multicast, .broadcast: return .multicast
        default: return nil
        }
    }
}

/// How the site view groups host names.
public enum SiteGrouping: String, Sendable, Codable {
    /// Each full host name is its own row.
    case fullName
    /// Host names are grouped under their registrable domain ("www.example.co.uk" → "example.co.uk").
    /// The group label is marked estimated; the full names are kept inside the group.
    case registrableDomain

    /// The site a full-name site falls under. A host that is its own registrable domain
    /// ("example.com") falls under the same group as its subdomains, not on a row of its own.
    public func group(_ site: Site) -> Site {
        guard self == .registrableDomain, let host = site.hostName,
              let domain = RegistrableDomain.of(host) else { return site }
        return Site(key: "domain:\(domain)", label: domain, hostName: domain, address: nil, nameSource: site.nameSource,
                    role: nil, isEstimated: true)
    }
}

/// Registrable domain ("eTLD+1") from a built-in list of public suffixes.
///
/// The list holds the generic and country suffixes plus the common second-level ones; a suffix
/// missing from it makes the result one label too short, which is why results are estimates.
public enum RegistrableDomain {
    /// Multi-label public suffixes in common use. Single-label TLDs need no entry.
    static let multiLabelSuffixes: Set<String> = [
        "co.uk", "org.uk", "ac.uk", "gov.uk", "ltd.uk", "plc.uk", "me.uk", "net.uk", "sch.uk", "nhs.uk",
        "com.au", "net.au", "org.au", "edu.au", "gov.au", "id.au", "asn.au",
        "co.nz", "org.nz", "net.nz", "govt.nz", "ac.nz",
        "co.jp", "ne.jp", "or.jp", "ac.jp", "go.jp", "gr.jp", "ad.jp", "ed.jp", "lg.jp",
        "co.kr", "or.kr", "ne.kr", "go.kr", "ac.kr", "re.kr",
        "com.cn", "net.cn", "org.cn", "gov.cn", "edu.cn", "ac.cn",
        "com.hk", "net.hk", "org.hk", "edu.hk", "gov.hk", "com.tw", "net.tw", "org.tw", "edu.tw", "gov.tw",
        "com.sg", "net.sg", "org.sg", "edu.sg", "gov.sg", "com.my", "net.my", "org.my",
        "co.in", "net.in", "org.in", "gen.in", "firm.in", "ind.in", "ac.in", "edu.in", "gov.in", "res.in",
        "co.id", "or.id", "ac.id", "go.id", "web.id", "co.th", "or.th", "ac.th", "go.th", "in.th",
        "com.br", "net.br", "org.br", "gov.br", "edu.br", "com.ar", "net.ar", "org.ar", "gob.ar",
        "com.mx", "net.mx", "org.mx", "gob.mx", "edu.mx", "com.co", "net.co", "org.co", "gov.co",
        "com.tr", "net.tr", "org.tr", "gov.tr", "edu.tr", "bel.tr", "av.tr", "gen.tr",
        "co.ir", "ac.ir", "org.ir", "net.ir", "gov.ir", "sch.ir", "id.ir",
        "com.sa", "net.sa", "org.sa", "gov.sa", "edu.sa", "com.eg", "gov.eg", "edu.eg",
        "co.za", "org.za", "gov.za", "ac.za", "net.za", "web.za", "co.il", "org.il", "ac.il", "gov.il", "net.il",
        "com.ua", "net.ua", "org.ua", "in.ua", "com.ru", "net.ru", "org.ru", "spb.ru", "msk.ru",
        "com.pl", "net.pl", "org.pl", "co.at", "or.at", "ac.at", "gv.at", "com.es", "nom.es", "org.es", "gob.es",
        "com.pt", "org.pt", "gov.pt", "com.gr", "net.gr", "org.gr", "gov.gr", "edu.gr",
        "com.pk", "net.pk", "org.pk", "gov.pk", "edu.pk", "com.vn", "net.vn", "org.vn", "gov.vn", "edu.vn",
        "com.ph", "net.ph", "org.ph", "gov.ph", "edu.ph", "com.ng", "org.ng", "gov.ng", "edu.ng",
        "co.ke", "or.ke", "ac.ke", "go.ke",
        // Shared hosting suffixes where each subdomain belongs to someone else.
        "github.io", "githubusercontent.com", "herokuapp.com", "appspot.com", "cloudfront.net",
        "azurewebsites.net", "blob.core.windows.net", "pages.dev", "workers.dev", "vercel.app", "netlify.app",
        "fly.dev", "web.app", "firebaseapp.com", "s3.amazonaws.com", "amazonaws.com",
    ]

    /// The registrable domain of `host`, or nil for an address or a bare suffix.
    public static func of(_ host: String) -> String? {
        let name = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        guard !name.isEmpty, IPAddress(name) == nil else { return nil }
        let labels = name.split(separator: ".").map(String.init)
        guard labels.count >= 2 else { return nil }
        // Longest matching multi-label suffix.
        for take in stride(from: min(labels.count, 4), through: 2, by: -1) {
            let suffix = labels.suffix(take).joined(separator: ".")
            if multiLabelSuffixes.contains(suffix) {
                return labels.count > take ? labels.suffix(take + 1).joined(separator: ".") : nil
            }
        }
        return labels.suffix(2).joined(separator: ".")
    }
}
