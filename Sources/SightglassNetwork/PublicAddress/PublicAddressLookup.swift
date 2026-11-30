import Foundation
import SightglassEngine

/// The public-address lookup switch. Off by default; only the URL the user configured is ever called.
public struct PublicAddressSettings: Sendable, Codable, Equatable {
    public var enabled: Bool
    /// The lookup the user chose. It must answer a GET with JSON.
    public var url: URL?

    /// Creates settings; off and unset by default.
    public init(enabled: Bool = false, url: URL? = nil) {
        self.enabled = enabled; self.url = url
    }
}

/// What a lookup service said about this Mac's public address.
public struct PublicAddressInfo: Sendable, Codable, Equatable {
    public var address: IPAddress
    public var city: String?
    public var region: String?
    public var country: String?
    /// The network operator or organisation, as the service names it.
    public var network: String?
    /// The autonomous system number, when given.
    public var asn: String?
    /// Which service answered.
    public var source: String
    public var fetchedAt: Date
}

/// Calls the configured lookup and reads the common JSON shapes (`ip`/`query`, `city`,
/// `region`/`regionName`, `country`/`country_name`, `org`/`isp`/`as`/`asn`).
public struct PublicAddressClient: Sendable {
    public var settings: PublicAddressSettings
    private let session: URLSession

    /// Creates a client. The session never uses a cache or stores cookies.
    public init(settings: PublicAddressSettings, timeout: TimeInterval = 10) {
        self.settings = settings
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        session = URLSession(configuration: configuration)
    }

    /// Looks the address up. Unavailable, with no network call, while the switch is off or no URL is set.
    public func lookup() async -> Reading<PublicAddressInfo> {
        guard settings.enabled else { return .unavailable(String(localized: "Public address lookup is off", bundle: .sightglass)) }
        guard let url = settings.url else { return .unavailable(String(localized: "No public address lookup is set", bundle: .sightglass)) }
        guard url.scheme == "https" || url.scheme == "http" else { return .unavailable(String(localized: "The lookup URL must be http or https", bundle: .sightglass)) }
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Sightglass", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                return .unavailable(String(localized: "The lookup answered HTTP \(http.statusCode)", bundle: .sightglass))
            }
            guard let info = Self.parse(data, source: url.host ?? url.absoluteString) else {
                return .unavailable(String(localized: "The lookup's answer had no IP address", bundle: .sightglass))
            }
            // Location and operator come from a third party's database: an estimate.
            return .estimated(info)
        } catch {
            return .unavailable(String(localized: "The lookup failed: \(error.localizedDescription)", bundle: .sightglass))
        }
    }

    /// Reads a lookup answer.
    public static func parse(_ data: Data, source: String, now: Date = Date()) -> PublicAddressInfo? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            // Plain-text services answer with the address alone.
            let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            return IPAddress(text).map { PublicAddressInfo(address: $0, source: source, fetchedAt: now) }
        }
        func string(_ keys: String...) -> String? {
            for k in keys {
                if let s = object[k] as? String, !s.isEmpty { return s }
                if let n = object[k] as? NSNumber { return n.stringValue }
            }
            return nil
        }
        guard let ip = string("ip", "query", "address", "ip_address").flatMap(IPAddress.init) else { return nil }
        var network = string("org", "isp", "organization", "as_name", "asn_org")
        var asn = string("asn", "as_number")
        if asn == nil, let combined = string("as"), combined.hasPrefix("AS") {
            let parts = combined.split(separator: " ", maxSplits: 1)
            asn = parts.first.map(String.init)
            if network == nil, parts.count == 2 { network = String(parts[1]) }
        }
        return PublicAddressInfo(address: ip, city: string("city"), region: string("region", "regionName", "region_name"),
                                 country: string("country_name", "country", "countryCode", "country_code"),
                                 network: network, asn: asn, source: source, fetchedAt: now)
    }
}

extension PublicAddressInfo {
    init(address: IPAddress, source: String, fetchedAt: Date) {
        self.init(address: address, city: nil, region: nil, country: nil, network: nil, asn: nil, source: source, fetchedAt: fetchedAt)
    }
}
