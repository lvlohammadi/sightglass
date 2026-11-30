import Foundation

/// The privileged helper's protocol: one JSON object per line over a Unix socket, version
/// first. The helper answers a fixed, read-only set of requests and nothing else.
public enum HelperProtocol {
    /// Bumped when a request or a response changes shape. The app and the helper must agree.
    public static let version = 3
    public static let label = "io.github.lvlohammadi.sightglass.helper"
    /// The socket, owned by the allowed user with mode 0600.
    public static let socketPath = "/var/run/\(label).socket"
    public static let installedExecutable = "/Library/PrivilegedHelperTools/\(label)"
    public static let launchdPlist = "/Library/LaunchDaemons/\(label).plist"
    /// The code-signing identifier a caller must carry (the app; the CLI for `sightglass top`).
    public static let allowedIdentifiers: Set<String> = ["io.github.lvlohammadi.sightglass", "io.github.lvlohammadi.sightglass.cli"]
    /// A request line longer than this is refused unread.
    public static let maxRequestBytes = 512
    /// At most this many processes are returned in one answer.
    public static let maxProcesses = 16_384
    /// At most this many listening sockets are returned in one answer.
    public static let maxSockets = 4_096
    /// At most this many per-process network rows are returned in one answer, busiest first.
    public static let maxNetworkEntries = 8_192
}

/// What may be asked. Nothing here writes, signals, or runs anything.
public enum HelperOperation: String, Codable, Sendable, CaseIterable {
    /// The helper's version and the protocol it speaks.
    case hello
    /// Counters for every process the caller cannot read itself: those owned by root and by
    /// other accounts (WindowServer, kernel tasks, other users' apps).
    case otherProcesses
    /// Listening sockets held by processes the caller cannot read (other accounts' servers, root's
    /// daemons), so every open port has an owner. Addresses and ports only, no traffic.
    case otherListeningPorts
    /// Byte and packet counters, per process and interface, of the network flows of processes the
    /// caller cannot read. Counters only: no addresses, no ports, no traffic content.
    case otherNetwork
}

public struct HelperRequest: Codable, Sendable, Equatable {
    public var version: Int
    public var id: Int
    public var operation: HelperOperation
    /// Every operation but `hello`: the caller's own user id; processes of this user are left out
    /// (the caller reads them itself). Must equal the connecting user's id.
    public var callerUID: UInt32?
    /// `otherListeningPorts`: also bound UDP sockets.
    public var includeUDP: Bool?

    public init(version: Int = HelperProtocol.version, id: Int, operation: HelperOperation, callerUID: UInt32? = nil,
                includeUDP: Bool? = nil) {
        self.version = version; self.id = id; self.operation = operation; self.callerUID = callerUID; self.includeUDP = includeUDP
    }
}

/// One process, as `proc_pid_rusage` and `proc_pidinfo` report it to root. No arguments and no
/// environment: what attribution and the figures need, and the working directory, which places
/// another account's process in a worktree (PRD 4.7).
public struct HelperProcess: Codable, Sendable, Equatable {
    public var pid: Int32
    public var parentPid: Int32
    public var uid: UInt32
    public var startMicroseconds: UInt64
    public var name: String
    public var path: String?
    public var cpuTimeNanoseconds: UInt64
    public var footprintBytes: UInt64
    public var diskBytesRead: UInt64
    public var diskBytesWritten: UInt64
    public var energyNanojoules: UInt64
    public var wakeups: UInt64
    public var threadCount: Int
    /// Nil when the kernel does not report it (version 1 helpers never sent it).
    public var workingDirectory: String?

    public init(pid: Int32, parentPid: Int32, uid: UInt32, startMicroseconds: UInt64, name: String, path: String?,
                cpuTimeNanoseconds: UInt64, footprintBytes: UInt64, diskBytesRead: UInt64, diskBytesWritten: UInt64,
                energyNanojoules: UInt64, wakeups: UInt64, threadCount: Int, workingDirectory: String? = nil) {
        self.workingDirectory = workingDirectory
        self.pid = pid; self.parentPid = parentPid; self.uid = uid; self.startMicroseconds = startMicroseconds
        self.name = name; self.path = path; self.cpuTimeNanoseconds = cpuTimeNanoseconds; self.footprintBytes = footprintBytes
        self.diskBytesRead = diskBytesRead; self.diskBytesWritten = diskBytesWritten; self.energyNanojoules = energyNanojoules
        self.wakeups = wakeups; self.threadCount = threadCount
    }
}

/// The network bytes of one process of another account (or root) on one interface and transport,
/// counted by the helper since `sinceMicroseconds`. Totals only grow while the helper runs.
public struct HelperProcessNetwork: Codable, Sendable, Equatable {
    public var pid: Int32
    public var uniqueProcessID: UInt64
    public var uid: UInt32
    public var name: String
    /// The flows' interface; nil for flows with no fixed interface.
    public var interface: String?
    /// "wifi", "wired" or "cellular" when every byte of those flows went over that medium.
    public var medium: String?
    /// "tcp", "udp" or "quic".
    public var provider: String
    public var rxBytes: UInt64
    public var txBytes: UInt64
    public var rxPackets: UInt64
    public var txPackets: UInt64
    /// When the helper started counting this row; everything before it is not in the totals.
    public var sinceMicroseconds: UInt64

    public init(pid: Int32, uniqueProcessID: UInt64, uid: UInt32, name: String, interface: String?, medium: String? = nil,
                provider: String, rxBytes: UInt64, txBytes: UInt64, rxPackets: UInt64 = 0, txPackets: UInt64 = 0,
                sinceMicroseconds: UInt64) {
        self.pid = pid; self.uniqueProcessID = uniqueProcessID; self.uid = uid; self.name = name; self.interface = interface
        self.medium = medium; self.provider = provider; self.rxBytes = rxBytes; self.txBytes = txBytes
        self.rxPackets = rxPackets; self.txPackets = txPackets; self.sinceMicroseconds = sinceMicroseconds
    }
}

public struct HelperResponse: Codable, Sendable, Equatable {
    public var version: Int
    public var id: Int
    /// Nil on success; a reason a person can read otherwise.
    public var error: String?
    public var helperVersion: String?
    public var processes: [HelperProcess]?
    public var sockets: [HelperListeningSocket]?
    public var takenAtMicroseconds: UInt64?
    /// `otherNetwork`: per-process totals, busiest first, at most `maxNetworkEntries`.
    public var network: [HelperProcessNetwork]?
    /// `otherNetwork`: when the helper's counting began. A different value means the helper
    /// restarted and every total started again.
    public var networkSinceMicroseconds: UInt64?

    public init(version: Int = HelperProtocol.version, id: Int, error: String? = nil, helperVersion: String? = nil,
                processes: [HelperProcess]? = nil, sockets: [HelperListeningSocket]? = nil, takenAtMicroseconds: UInt64? = nil,
                network: [HelperProcessNetwork]? = nil, networkSinceMicroseconds: UInt64? = nil) {
        self.version = version; self.id = id; self.error = error; self.helperVersion = helperVersion
        self.processes = processes; self.sockets = sockets; self.takenAtMicroseconds = takenAtMicroseconds
        self.network = network; self.networkSinceMicroseconds = networkSinceMicroseconds
    }
}

/// Encoding, decoding and validation, shared by the helper and the app.
public enum HelperCodec {
    public enum Refusal: Error, Equatable, CustomStringConvertible {
        case tooLong
        case unreadable
        case wrongVersion(Int)
        case wrongCaller

        public var description: String {
            switch self {
            case .tooLong: "request too long"
            case .unreadable: "request is not a valid request"
            case .wrongVersion(let v): "protocol \(v) is not \(HelperProtocol.version)"
            case .wrongCaller: "the caller's user id does not match the connection"
            }
        }
    }

    public static func encode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var data = try encoder.encode(value)
        data.append(0x0A)
        return data
    }

    /// A request line, checked: size, shape, version, and that `callerUID` is the connecting
    /// user (`peerUID`). An unknown operation fails decoding.
    public static func request(from line: Data, peerUID: UInt32) throws(Refusal) -> HelperRequest {
        guard line.count <= HelperProtocol.maxRequestBytes else { throw .tooLong }
        let request: HelperRequest
        do { request = try JSONDecoder().decode(HelperRequest.self, from: line) } catch { throw .unreadable }
        guard request.version == HelperProtocol.version else { throw .wrongVersion(request.version) }
        if request.operation != .hello {
            guard request.callerUID == peerUID else { throw .wrongCaller }
        }
        return request
    }

    public static func response(from line: Data) throws -> HelperResponse {
        try JSONDecoder().decode(HelperResponse.self, from: line)
    }
}

/// Who may connect: the user the owner installed the helper for, running a program signed
/// with one of the app's identifiers. With an ad-hoc signature there is no team to check, so
/// the identifier proves less than it would with a Developer ID; the user id is what keeps
/// other accounts out, and every answer is read-only.
public struct CallerPolicy: Sendable, Equatable {
    public var allowedUID: UInt32
    public var identifiers: Set<String>

    public init(allowedUID: UInt32, identifiers: Set<String> = HelperProtocol.allowedIdentifiers) {
        self.allowedUID = allowedUID; self.identifiers = identifiers
    }

    public enum Verdict: Equatable, Sendable {
        case allowed
        case refused(String)
    }

    /// `signingIdentifier` is nil when the caller's code signature is missing or invalid.
    public func check(peerUID: UInt32, signingIdentifier: String?) -> Verdict {
        guard peerUID == allowedUID else { return .refused("user \(peerUID) is not the installing user") }
        guard let signingIdentifier else { return .refused("the caller is not validly signed") }
        guard identifiers.contains(signingIdentifier) else { return .refused("\(signingIdentifier) is not Sightglass") }
        return .allowed
    }
}
