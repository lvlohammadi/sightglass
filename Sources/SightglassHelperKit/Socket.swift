import Darwin
import Foundation

/// The helper's Unix socket: one request and one answer per connection.
public enum HelperSocket {
    /// Creates the listening socket at `path`, owned by `ownerUID` with mode 0600, so only
    /// that user (and root) can connect. Replaces a stale socket file.
    public static func listen(path: String, ownerUID: uid_t?) throws -> Int32 {
        unlink(path)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        var address = try Self.address(path)
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard bound == 0 else { let e = errno; close(fd); throw POSIXError(.init(rawValue: e) ?? .EIO) }
        if let ownerUID { _ = chown(path, ownerUID, 0) }
        chmod(path, 0o600)
        guard Darwin.listen(fd, 8) == 0 else { let e = errno; close(fd); throw POSIXError(.init(rawValue: e) ?? .EIO) }
        return fd
    }

    /// Who is on the other end: the user id and the audit token (for the code-signing check).
    public static func peer(_ fd: Int32) -> (uid: uid_t, token: audit_token_t?)? {
        var uid: uid_t = 0, gid: gid_t = 0
        guard getpeereid(fd, &uid, &gid) == 0 else { return nil }
        var token = audit_token_t()
        var length = socklen_t(MemoryLayout<audit_token_t>.size)
        let hasToken = getsockopt(fd, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &length) == 0
        return (uid, hasToken ? token : nil)
    }

    /// Reads up to the first newline, at most `limit` bytes. Nil on timeout, close or overflow.
    public static func readLine(_ fd: Int32, limit: Int) -> Data? {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while data.count <= limit {
            let n = recv(fd, &buffer, buffer.count, 0)
            // A signal that arrives during the read is not the end of the request.
            if n < 0, errno == EINTR { continue }
            guard n > 0 else { return nil }
            if let newline = buffer[0..<n].firstIndex(of: 0x0A) {
                data.append(contentsOf: buffer[0..<newline])
                return data.count <= limit ? data : nil
            }
            data.append(contentsOf: buffer[0..<n])
        }
        return nil
    }

    public static func writeAll(_ fd: Int32, _ data: Data) -> Bool {
        data.withUnsafeBytes { raw -> Bool in
            var offset = 0
            while offset < raw.count {
                let n = send(fd, raw.baseAddress! + offset, raw.count - offset, 0)
                if n < 0, errno == EINTR { continue }
                guard n > 0 else { return false }
                offset += n
            }
            return true
        }
    }

    /// No SIGPIPE when the other end has gone, and timeouts on both directions.
    public static func configure(_ fd: Int32, timeout: Double) {
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        var tv = timeval(tv_sec: Int(timeout), tv_usec: Int32((timeout - Double(Int(timeout))) * 1_000_000))
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    }

    static func address(_ path: String) throws -> sockaddr_un {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { throw POSIXError(.ENAMETOOLONG) }
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            for (i, b) in bytes.enumerated() { raw[i] = b }
            raw[bytes.count] = 0
        }
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        return address
    }
}

/// Serves connections on a listening socket until it is closed.
public struct HelperServer: Sendable {
    public var policy: CallerPolicy
    /// The caller's code-signing identifier from its audit token; nil if unsigned or invalid.
    public var signingIdentifier: @Sendable (audit_token_t?) -> String?
    /// Answers a request that passed every check.
    public var handle: @Sendable (HelperRequest, uid_t) -> HelperResponse

    public init(policy: CallerPolicy, signingIdentifier: @escaping @Sendable (audit_token_t?) -> String?,
                handle: @escaping @Sendable (HelperRequest, uid_t) -> HelperResponse) {
        self.policy = policy; self.signingIdentifier = signingIdentifier; self.handle = handle
    }

    /// Whether a failed `accept` ends the server. Only a listener that is closed or is no longer
    /// a listening socket does; a connection that went away or a full descriptor table passes.
    static func acceptFailureIsFinal(_ code: Int32) -> Bool {
        code == EBADF || code == EINVAL || code == ENOTSOCK
    }

    /// Accepts and answers connections one at a time; returns when `listener` is closed.
    public func run(listener: Int32) {
        while true {
            let fd = accept(listener, nil, nil)
            if fd < 0 {
                let code = errno
                if code == EINTR { continue }
                if Self.acceptFailureIsFinal(code) { return }
                // Out of descriptors (EMFILE, ENFILE) lasts a while: wait instead of spinning.
                if code != ECONNABORTED { usleep(100_000) }
                continue
            }
            serve(fd)
            close(fd)
        }
    }

    /// One connection: check the caller, read one request, answer it.
    public func serve(_ fd: Int32) {
        HelperSocket.configure(fd, timeout: 2)
        guard let peer = HelperSocket.peer(fd) else { return }
        let line = HelperSocket.readLine(fd, limit: HelperProtocol.maxRequestBytes)
        let response: HelperResponse
        if case .refused(let reason) = policy.check(peerUID: peer.uid, signingIdentifier: signingIdentifier(peer.token)) {
            response = HelperResponse(id: 0, error: "refused: \(reason)")
        } else if let line {
            do {
                let request = try HelperCodec.request(from: line, peerUID: peer.uid)
                response = handle(request, peer.uid)
            } catch {
                response = HelperResponse(id: 0, error: "refused: \(error)")
            }
        } else {
            response = HelperResponse(id: 0, error: "refused: \(HelperCodec.Refusal.tooLong)")
        }
        if let data = try? HelperCodec.encode(response) { _ = HelperSocket.writeAll(fd, data) }
    }
}

/// The app's side: one request, one answer, short timeouts, nil when the helper is absent.
public enum HelperClient {
    public static func send(_ request: HelperRequest, path: String = HelperProtocol.socketPath, timeout: Double = 1) -> HelperResponse? {
        guard access(path, F_OK) == 0 else { return nil }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        HelperSocket.configure(fd, timeout: timeout)
        guard var address = try? HelperSocket.address(path) else { return nil }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard connected == 0, let data = try? HelperCodec.encode(request), HelperSocket.writeAll(fd, data),
              let line = HelperSocket.readLine(fd, limit: 64 * 1024 * 1024) else { return nil }
        return try? HelperCodec.response(from: line)
    }
}
