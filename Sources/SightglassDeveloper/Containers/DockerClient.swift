import Foundation

/// A runtime answered with an error status.
public struct DockerAPIError: Error, Sendable, Equatable, CustomStringConvertible {
    /// HTTP status.
    public var status: Int
    /// The runtime's error message.
    public var message: String
    /// An error.
    public init(status: Int, message: String) { self.status = status; self.message = message }
    /// The status and message for a person.
    public var description: String { "The runtime answered \(status): \(message)" }
}

/// The Docker Engine API calls Sightglass makes, over `UnixSocketHTTPClient`.
///
/// Reading calls are used by `ContainerSampler`, which turns the wire format into
/// `ContainerInfo`. `start`, `stop` and `restart` exist for
/// the panel's buttons, which must confirm with the user first; they are not
/// called anywhere in this module.
public struct DockerClient: Sendable {
    /// The HTTP client underneath.
    public let http: UnixSocketHTTPClient

    /// A client for the socket at `socketPath`.
    public init(socketPath: String, timeout: Duration = .seconds(3)) {
        http = UnixSocketHTTPClient(socketPath: socketPath, timeout: timeout)
    }

    /// A client over an existing HTTP client.
    public init(http: UnixSocketHTTPClient) { self.http = http }

    /// `GET /_ping`: true when the daemon answers "OK".
    public func ping() throws -> Bool {
        let r = try http.request("GET", "/_ping")
        return r.status == 200 && String(decoding: r.body, as: UTF8.self).hasPrefix("OK")
    }

    /// `GET /version`.
    func version() throws -> DockerVersion { try get("/version") }

    /// `GET /info`.
    func info() throws -> DockerInfo { try get("/info") }

    /// `GET /containers/json`, stopped containers included when `all` is true.
    func containers(all: Bool = true) throws -> [DockerContainerSummary] {
        try get(all ? "/containers/json?all=1" : "/containers/json")
    }

    /// `GET /containers/{id}/json`.
    func inspect(_ id: String) throws -> DockerContainerInspect {
        try get("/containers/\(Self.escape(id))/json")
    }

    /// One statistics sample. With `oneShot` the runtime answers at once and leaves
    /// `precpu_stats` empty, so CPU needs the caller's previous sample. Without it the
    /// runtime waits for a second sample of its own (one to two seconds) and fills both.
    func stats(_ id: String, oneShot: Bool = true) throws -> DockerStats {
        try get("/containers/\(Self.escape(id))/stats?stream=false" + (oneShot ? "&one-shot=true" : ""))
    }

    /// `POST /containers/{id}/start`. Changes the container: confirm with the user first.
    public func start(_ id: String) throws { try post("/containers/\(Self.escape(id))/start") }

    /// `POST /containers/{id}/stop`. Changes the container: confirm with the user first.
    public func stop(_ id: String, timeoutSeconds: Int? = nil) throws {
        try post("/containers/\(Self.escape(id))/stop" + (timeoutSeconds.map { "?t=\($0)" } ?? ""))
    }

    /// `POST /containers/{id}/restart`. Changes the container: confirm with the user first.
    public func restart(_ id: String, timeoutSeconds: Int? = nil) throws {
        try post("/containers/\(Self.escape(id))/restart" + (timeoutSeconds.map { "?t=\($0)" } ?? ""))
    }

    private func get<T: Decodable>(_ path: String) throws -> T {
        let response = try http.request("GET", path)
        guard (200..<300).contains(response.status) else { throw Self.error(response) }
        return try JSONDecoder().decode(T.self, from: response.body)
    }

    private func post(_ path: String) throws {
        let response = try http.request("POST", path)
        // 304: already started or already stopped.
        guard (200..<300).contains(response.status) || response.status == 304 else { throw Self.error(response) }
    }

    static func error(_ response: HTTPResponse) -> DockerAPIError {
        struct Message: Decodable { var message: String? }
        let message = (try? JSONDecoder().decode(Message.self, from: response.body))?.message
            ?? String(decoding: response.body.prefix(200), as: UTF8.self)
        return DockerAPIError(status: response.status, message: message)
    }

    /// Container ids and names are `[a-zA-Z0-9][a-zA-Z0-9_.-]`; anything else is percent-encoded.
    static func escape(_ id: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "_.-")
        return id.addingPercentEncoding(withAllowedCharacters: allowed) ?? id
    }
}
