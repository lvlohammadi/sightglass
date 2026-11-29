import Foundation

/// One HTTP request the module makes.
public struct HTTPRequest: Sendable, Equatable {
    /// The full URL.
    public var url: URL
    /// "GET" or "POST".
    public var method: String
    /// JSON body for POST.
    public var body: Data?
    /// Seconds before the request is abandoned.
    public var timeout: Double

    /// A request; GET with a 1 s timeout unless told otherwise.
    public init(url: URL, method: String = "GET", body: Data? = nil, timeout: Double = 1) {
        self.url = url; self.method = method; self.body = body; self.timeout = timeout
    }
}

/// What came back.
public struct HTTPResponse: Sendable, Equatable {
    /// HTTP status code.
    public var status: Int
    /// The body, at most `HTTPClientError.maximumBody` bytes.
    public var body: Data

    /// A response.
    public init(status: Int, body: Data) { self.status = status; self.body = body }
}

/// Why a request failed, in words a person can read.
public struct HTTPClientError: Error, Sendable, Equatable, CustomStringConvertible {
    /// The message shown behind a dash.
    public var message: String
    /// A failure with `message`.
    public init(_ message: String) { self.message = message }
    /// The message.
    public var description: String { message }

    /// Bodies above this size are refused: no status page or model listing is near it.
    public static let maximumBody = 4 << 20
}

/// Sends HTTP requests. A protocol so tests replace the network.
public protocol HTTPClient: Sendable {
    /// Sends `request` and returns the response, or throws `HTTPClientError`.
    func send(_ request: HTTPRequest) async throws -> HTTPResponse
}

/// `URLSession` with no cache, no cookies, no proxy and no credentials, limited to a set of hosts.
///
/// Two instances exist in the module: one limited to loopback addresses (model servers),
/// one limited to the status pages the user enabled. Any other host is refused before a
/// connection is opened.
public final class RestrictedHTTPClient: HTTPClient {
    private let session: URLSession
    private let allowedHosts: Set<String>

    /// Hosts a model-server client may contact.
    public static let loopbackHosts: Set<String> = ["localhost", "127.0.0.1", "::1", "[::1]"]

    /// A client that only contacts `allowedHosts` (compared case-insensitively).
    public init(allowedHosts: Set<String>) {
        self.allowedHosts = Set(allowedHosts.map { $0.lowercased() })
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.connectionProxyDictionary = [:]
        configuration.waitsForConnectivity = false
        configuration.httpMaximumConnectionsPerHost = 2
        configuration.httpAdditionalHeaders = ["User-Agent": "Sightglass"]
        session = URLSession(configuration: configuration)
    }

    deinit { session.invalidateAndCancel() }

    /// True when `url` is one this client may contact.
    public func allows(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased(), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            return false
        }
        return allowedHosts.contains(host)
    }

    public func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        guard allows(request.url) else {
            throw HTTPClientError("Refused: \(request.url.host ?? "this host") is not one Sightglass may contact")
        }
        var r = URLRequest(url: request.url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: request.timeout)
        r.httpMethod = request.method
        if let body = request.body {
            r.httpBody = body
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        do {
            let (data, response) = try await session.data(for: r)
            guard let http = response as? HTTPURLResponse else { throw HTTPClientError("Not an HTTP response") }
            guard data.count <= HTTPClientError.maximumBody else { throw HTTPClientError("The response was larger than 4 MB") }
            return HTTPResponse(status: http.statusCode, body: data)
        } catch let error as HTTPClientError {
            throw error
        } catch let error as URLError {
            switch error.code {
            case .timedOut: throw HTTPClientError("No answer within \(Self.seconds(request.timeout))")
            case .cannotConnectToHost, .networkConnectionLost: throw HTTPClientError("Nothing is listening")
            case .notConnectedToInternet: throw HTTPClientError("Not connected")
            case .cannotFindHost, .dnsLookupFailed: throw HTTPClientError("The name did not resolve")
            default: throw HTTPClientError(error.localizedDescription)
            }
        } catch {
            throw HTTPClientError(error.localizedDescription)
        }
    }

    static func seconds(_ s: Double) -> String { s < 1 ? "\(Int((s * 1000).rounded())) ms" : String(format: "%.0f s", s) }
}
