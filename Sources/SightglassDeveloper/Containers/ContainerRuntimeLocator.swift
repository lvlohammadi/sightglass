import Darwin
import Foundation

/// A container runtime that serves the Docker-compatible API on a Unix socket.
public struct ContainerRuntimeEndpoint: Sendable, Codable, Equatable, Hashable {
    /// Which product the socket belongs to.
    public enum Kind: String, Sendable, Codable, CaseIterable {
        case dockerDesktop, orbStack, colima, rancherDesktop, podman, other
        /// Apple's `container` tool: no socket; read through its command line (`AppleContainerRuntime`).
        case appleContainer

        /// The product's name.
        public var displayName: String {
            switch self {
            case .dockerDesktop: "Docker Desktop"
            case .orbStack: "OrbStack"
            case .colima: "Colima"
            case .rancherDesktop: "Rancher Desktop"
            case .podman: "Podman"
            case .other: "Docker-compatible runtime"
            case .appleContainer: "Apple container"
            }
        }

        /// The engine's owner key for the runtime's own processes (`OwnerClassifier`).
        public var ownerKey: String? {
            switch self {
            case .dockerDesktop: "docker"
            case .orbStack: "orbstack"
            case .colima: "colima"
            case .rancherDesktop: "rancher-desktop"
            case .podman: "podman"
            case .appleContainer: "apple-container"
            case .other: nil
            }
        }
    }

    /// Which product it is.
    public var kind: Kind
    /// The socket path as found (it may be a symbolic link).
    public var socketPath: String
    /// The socket with links resolved; two candidates with the same value are one runtime.
    public var resolvedPath: String

    /// An endpoint.
    public init(kind: Kind, socketPath: String, resolvedPath: String) {
        self.kind = kind; self.socketPath = socketPath; self.resolvedPath = resolvedPath
    }
}

/// Finds runtime sockets by checking known paths. Checking is a `stat` per path:
/// with no runtime installed it costs a few microseconds and opens nothing.
public struct ContainerRuntimeLocator: Sendable {
    /// A path to check and the runtime it belongs to.
    public struct Candidate: Sendable, Equatable {
        /// The product this path belongs to.
        public var kind: ContainerRuntimeEndpoint.Kind
        /// Where the socket would be.
        public var path: String
        /// A candidate path.
        public init(kind: ContainerRuntimeEndpoint.Kind, path: String) { self.kind = kind; self.path = path }
    }

    /// Paths checked, in order.
    public var candidates: [Candidate]

    /// Known socket paths for `home`, plus `DOCKER_HOST` when it names a Unix socket.
    public init(home: String = NSHomeDirectory(), environment: [String: String] = ProcessInfo.processInfo.environment) {
        var list: [Candidate] = []
        if let host = environment["DOCKER_HOST"], host.hasPrefix("unix://") {
            let path = String(host.dropFirst("unix://".count))
            list.append(Candidate(kind: Self.kind(forPath: path), path: path))
        }
        let tmp = environment["TMPDIR"].map { $0.hasSuffix("/") ? String($0.dropLast()) : $0 }
        list += [
            Candidate(kind: .dockerDesktop, path: home + "/.docker/run/docker.sock"),
            Candidate(kind: .orbStack, path: home + "/.orbstack/run/docker.sock"),
            Candidate(kind: .colima, path: home + "/.colima/default/docker.sock"),
            Candidate(kind: .colima, path: home + "/.config/colima/default/docker.sock"),
            Candidate(kind: .rancherDesktop, path: home + "/.rd/docker.sock"),
            Candidate(kind: .podman, path: home + "/.local/share/containers/podman/machine/podman.sock"),
            Candidate(kind: .podman, path: home + "/.local/share/containers/podman/machine/podman-machine-default/podman.sock"),
        ]
        if let tmp {
            list.append(Candidate(kind: .podman, path: tmp + "/podman/podman-machine-default-api.sock"))
        }
        list.append(Candidate(kind: .other, path: "/var/run/docker.sock"))
        candidates = list
    }

    /// A locator that checks exactly `candidates`.
    public init(candidates: [Candidate]) { self.candidates = candidates }

    /// Sockets that exist, one per runtime: a link (such as `/var/run/docker.sock`)
    /// to a socket already found counts once, under the product it points to.
    public func locate() -> [ContainerRuntimeEndpoint] {
        var byResolved: [String: ContainerRuntimeEndpoint] = [:]
        var order: [String] = []
        for candidate in candidates {
            var st = stat()
            guard stat(candidate.path, &st) == 0, st.st_mode & S_IFMT == S_IFSOCK else { continue }
            let resolved = Self.resolve(candidate.path)
            let kind = candidate.kind == .other ? Self.kind(forPath: resolved) : candidate.kind
            if byResolved[resolved] == nil {
                order.append(resolved)
                byResolved[resolved] = ContainerRuntimeEndpoint(kind: kind, socketPath: candidate.path, resolvedPath: resolved)
            }
        }
        return order.compactMap { byResolved[$0] }
    }

    /// Guesses the product from where a socket lives.
    static func kind(forPath path: String) -> ContainerRuntimeEndpoint.Kind {
        if path.contains("/.docker/") { return .dockerDesktop }
        if path.contains("/.orbstack/") { return .orbStack }
        if path.contains("colima") || path.contains("/.lima/") { return .colima }
        if path.contains("/.rd/") { return .rancherDesktop }
        if path.contains("podman") { return .podman }
        return .other
    }

    static func resolve(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }
}
