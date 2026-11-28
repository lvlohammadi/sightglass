import Darwin
import Foundation

/// An HTTP/1.1 response.
public struct HTTPResponse: Sendable, Equatable {
    /// HTTP status code.
    public var status: Int
    /// Header names in lower case.
    public var headers: [String: String]
    /// Body with any transfer coding removed.
    public var body: Data

    /// A response.
    public init(status: Int, headers: [String: String], body: Data) {
        self.status = status; self.headers = headers; self.body = body
    }
}

/// Why a request over the socket failed, written for a person.
public enum SocketHTTPError: Error, Sendable, Equatable, CustomStringConvertible {
    case socketMissing(String)
    case pathTooLong(String)
    case connectFailed(String, Int32)
    case timedOut(String)
    case closedEarly
    case malformed(String)
    case tooLarge

    /// The reason in plain words.
    public var description: String {
        switch self {
        case .socketMissing(let path): "No socket at \(path)"
        case .pathTooLong(let path): "Socket path is too long for a Unix socket: \(path)"
        case .connectFailed(let path, let code): "Could not connect to \(path): \(String(cString: strerror(code)))"
        case .timedOut(let what): "Timed out \(what)"
        case .closedEarly: "The runtime closed the connection before the response was complete"
        case .malformed(let why): "The runtime sent a response that could not be read: \(why)"
        case .tooLarge: "The response was larger than the limit"
        }
    }
}

/// A minimal HTTP/1.1 client over a Unix domain socket, with no third-party code.
///
/// One request per connection (`Connection: close`). Bodies are read by
/// `Content-Length`, by chunked transfer coding, or to the end of the stream.
/// Every step has a shared deadline; `SIGPIPE` is suppressed so a socket that
/// disappears mid-request is an error, not a crash.
public struct UnixSocketHTTPClient: Sendable {
    /// Path of the Unix socket.
    public let socketPath: String
    /// Deadline for the whole request, from connect to the last byte.
    public var timeout: Duration
    /// Responses larger than this fail instead of filling memory.
    public var maxResponseBytes: Int

    /// A client for the socket at `socketPath`.
    public init(socketPath: String, timeout: Duration = .seconds(3), maxResponseBytes: Int = 32 << 20) {
        self.socketPath = socketPath; self.timeout = timeout; self.maxResponseBytes = maxResponseBytes
    }

    /// Sends one request and reads the whole response.
    public func request(_ method: String, _ path: String, body: Data? = nil,
                        contentType: String = "application/json") throws -> HTTPResponse {
        let deadline = ContinuousClock.now + timeout
        let fd = try connect(deadline: deadline)
        defer { close(fd) }

        var head = "\(method) \(path) HTTP/1.1\r\nHost: localhost\r\nUser-Agent: Sightglass\r\nAccept: application/json\r\nConnection: close\r\n"
        if let body {
            head += "Content-Type: \(contentType)\r\nContent-Length: \(body.count)\r\n"
        } else if method != "GET" && method != "HEAD" {
            head += "Content-Length: 0\r\n"
        }
        head += "\r\n"
        var payload = Data(head.utf8)
        if let body { payload.append(body) }
        try writeAll(fd, payload, deadline: deadline)

        var parser = HTTPResponseParser(maxBytes: maxResponseBytes, isHead: method == "HEAD")
        var buffer = [UInt8](repeating: 0, count: 65_536)
        while true {
            if let response = try parser.response() { return response }
            try wait(fd, for: Int16(POLLIN), deadline: deadline, what: "waiting for the runtime to answer \(path)")
            let n = read(fd, &buffer, buffer.count)
            if n > 0 {
                try parser.append(buffer[0..<n])
            } else if n == 0 {
                return try parser.finishAtEndOfStream()
            } else if errno != EINTR && errno != EAGAIN {
                if errno == ECONNRESET { throw SocketHTTPError.closedEarly }
                throw SocketHTTPError.connectFailed(socketPath, errno)
            }
        }
    }

    private func connect(deadline: ContinuousClock.Instant) throws -> Int32 {
        var st = stat()
        guard stat(socketPath, &st) == 0, st.st_mode & S_IFMT == S_IFSOCK else {
            throw SocketHTTPError.socketMissing(socketPath)
        }
        var address = sockaddr_un()
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        let bytes = Array(socketPath.utf8)
        guard bytes.count < capacity else { throw SocketHTTPError.pathTooLong(socketPath) }
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: bytes)
            raw[bytes.count] = 0
        }

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw SocketHTTPError.connectFailed(socketPath, errno) }
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)

        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        if result != 0 {
            let code = errno
            guard code == EINPROGRESS || code == EAGAIN else {
                close(fd)
                throw SocketHTTPError.connectFailed(socketPath, code)
            }
            do {
                try wait(fd, for: Int16(POLLOUT), deadline: deadline, what: "connecting to \(socketPath)")
            } catch {
                close(fd)
                throw error
            }
            var soError: Int32 = 0
            var length = socklen_t(MemoryLayout<Int32>.size)
            getsockopt(fd, SOL_SOCKET, SO_ERROR, &soError, &length)
            if soError != 0 {
                close(fd)
                throw SocketHTTPError.connectFailed(socketPath, soError)
            }
        }
        return fd
    }

    private func writeAll(_ fd: Int32, _ data: Data, deadline: ContinuousClock.Instant) throws {
        var offset = 0
        let bytes = [UInt8](data)
        while offset < bytes.count {
            let n = bytes[offset...].withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
            if n > 0 { offset += n; continue }
            if n < 0 && (errno == EAGAIN || errno == EINTR) {
                try wait(fd, for: Int16(POLLOUT), deadline: deadline, what: "sending the request")
                continue
            }
            if errno == EPIPE || errno == ECONNRESET { throw SocketHTTPError.closedEarly }
            throw SocketHTTPError.connectFailed(socketPath, errno)
        }
    }

    private func wait(_ fd: Int32, for events: Int16, deadline: ContinuousClock.Instant, what: String) throws {
        while true {
            let remaining = ContinuousClock.now.duration(to: deadline)
            guard remaining > .zero else { throw SocketHTTPError.timedOut(what) }
            let ms = Int32(clamping: max(1, remaining.components.seconds * 1_000
                                          + remaining.components.attoseconds / 1_000_000_000_000_000))
            var p = pollfd(fd: fd, events: events, revents: 0)
            let ready = poll(&p, 1, ms)
            if ready > 0 { return }
            if ready < 0 && errno != EINTR { throw SocketHTTPError.connectFailed(socketPath, errno) }
        }
    }
}

/// Incremental HTTP/1.1 response parser: status line, headers, then a body by
/// length, chunks or end of stream.
struct HTTPResponseParser {
    let maxBytes: Int
    let isHead: Bool
    private var data = Data()
    private var headerEnd: Int?
    private var status = 0
    private var headers: [String: String] = [:]
    /// Bytes of the input the last complete response took, interim responses included.
    private(set) var consumed = 0
    private var interimBytes = 0

    init(maxBytes: Int, isHead: Bool = false) { self.maxBytes = maxBytes; self.isHead = isHead }

    mutating func append(_ bytes: ArraySlice<UInt8>) throws {
        data.append(contentsOf: bytes)
        if data.count > maxBytes { throw SocketHTTPError.tooLarge }
    }

    /// The response once it is complete, nil while more bytes are needed.
    mutating func response() throws -> HTTPResponse? {
        if headerEnd == nil {
            guard let end = data.firstRange(of: Data("\r\n\r\n".utf8)) else { return nil }
            try parseHead(data[data.startIndex..<end.lowerBound])
            headerEnd = end.upperBound
            // A 1xx interim response is followed by the real one.
            if (100..<200).contains(status) {
                interimBytes += data.distance(from: data.startIndex, to: end.upperBound)
                data = Data(data[end.upperBound...])
                headerEnd = nil; headers = [:]
                return try response()
            }
        }
        guard let start = headerEnd else { return nil }
        let body = data[start...]
        let headBytes = interimBytes + data.distance(from: data.startIndex, to: start)
        if isHead || status == 204 || status == 304 {
            consumed = headBytes
            return HTTPResponse(status: status, headers: headers, body: Data())
        }
        if headers["transfer-encoding"]?.lowercased().contains("chunked") == true {
            guard let (decoded, used) = try Self.dechunkCounting(body) else { return nil }
            consumed = headBytes + used
            return HTTPResponse(status: status, headers: headers, body: decoded)
        }
        if let lengthText = headers["content-length"] {
            guard let length = Int(lengthText.trimmingCharacters(in: .whitespaces)), length >= 0 else {
                throw SocketHTTPError.malformed("bad Content-Length \(lengthText)")
            }
            guard body.count >= length else { return nil }
            consumed = headBytes + length
            return HTTPResponse(status: status, headers: headers, body: Data(body.prefix(length)))
        }
        return nil     // read to the end of the stream
    }

    /// Called when the peer closed the connection.
    mutating func finishAtEndOfStream() throws -> HTTPResponse {
        if let complete = try response() { return complete }
        guard let start = headerEnd,
              headers["transfer-encoding"] == nil, headers["content-length"] == nil else {
            throw SocketHTTPError.closedEarly
        }
        consumed = interimBytes + data.count
        return HTTPResponse(status: status, headers: headers, body: Data(data[start...]))
    }

    private mutating func parseHead(_ head: Data) throws {
        let text = String(decoding: head, as: UTF8.self)
        var lines = text.components(separatedBy: "\r\n")
        guard !lines.isEmpty else { throw SocketHTTPError.malformed("empty response") }
        let statusLine = lines.removeFirst().split(separator: " ", maxSplits: 2)
        guard statusLine.count >= 2, statusLine[0].hasPrefix("HTTP/1."), let code = Int(statusLine[1]) else {
            throw SocketHTTPError.malformed("bad status line")
        }
        status = code
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[name] = headers[name].map { $0 + ", " + value } ?? value
        }
    }

    /// Decodes a chunked body; nil while the terminating zero-size chunk has not arrived.
    static func dechunk(_ body: Data) throws -> Data? { try dechunkCounting(body)?.0 }

    /// The decoded body and how many input bytes it took.
    static func dechunkCounting(_ body: Data) throws -> (Data, Int)? {
        var output = Data()
        var index = body.startIndex
        let crlf = Data("\r\n".utf8)
        while true {
            guard let lineEnd = body[index...].firstRange(of: crlf) else { return nil }
            let sizeLine = String(decoding: body[index..<lineEnd.lowerBound], as: UTF8.self)
            let sizeText = sizeLine.split(separator: ";", maxSplits: 1).first.map(String.init) ?? ""
            guard let size = Int(sizeText.trimmingCharacters(in: .whitespaces), radix: 16), size >= 0 else {
                throw SocketHTTPError.malformed("bad chunk size \"\(sizeLine)\"")
            }
            let dataStart = lineEnd.upperBound
            if size == 0 {
                // Optional trailers, then an empty line.
                var cursor = dataStart
                while true {
                    guard let end = body[cursor...].firstRange(of: crlf) else { return nil }
                    if end.lowerBound == cursor { return (output, body.distance(from: body.startIndex, to: end.upperBound)) }
                    cursor = end.upperBound
                }
            }
            guard body.distance(from: dataStart, to: body.endIndex) >= size + 2 else { return nil }
            let dataEnd = body.index(dataStart, offsetBy: size)
            output.append(body[dataStart..<dataEnd])
            guard body[dataEnd..<body.index(dataEnd, offsetBy: 2)] == crlf else {
                throw SocketHTTPError.malformed("chunk not followed by CRLF")
            }
            index = body.index(dataEnd, offsetBy: 2)
        }
    }
}
