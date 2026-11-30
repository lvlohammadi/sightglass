import Darwin
import Dispatch
import Foundation
import Synchronization

// The private NetworkStatistics C interface, loaded with dlopen so a missing or changed
// framework degrades to "unavailable" instead of failing at launch. No public header exists;
// the shapes below were checked on macOS 27.2.1 (see the pull request for the investigation).
//
//   NStatManagerRef NStatManagerCreate(CFAllocatorRef, dispatch_queue_t, void (^)(NStatSourceRef, void *));
//   void NStatManagerDestroy(NStatManagerRef);
//   void NStatManagerAddAllTCP(NStatManagerRef);  void NStatManagerAddAllUDP(NStatManagerRef);
//   void NStatManagerQueryAllSources(NStatManagerRef, void (^)(void));  // fires the counts blocks
//   void NStatManagerQueryAllSourcesDescriptions(NStatManagerRef, void (^)(void));  // description blocks
//   void NStatSourceQueryDescription(NStatSourceRef);
//   void NStatSourceSetDescriptionBlock(NStatSourceRef, void (^)(CFDictionaryRef));
//   void NStatSourceSetCountsBlock(NStatSourceRef, void (^)(CFDictionaryRef));
//   void NStatSourceSetRemovedBlock(NStatSourceRef, void (^)(void));
//
// Block parameters of a @convention(c) function type are non-escaping by default; the framework
// keeps them, so they must be @escaping or Swift traps at the first callback.

private typealias NewSourceBlock = @convention(block) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?) -> Void
private typealias DictionaryBlock = @convention(block) (CFDictionary?) -> Void
private typealias VoidBlock = @convention(block) () -> Void
private typealias CreateFn = @convention(c) (CFAllocator?, DispatchQueue, @escaping NewSourceBlock) -> UnsafeMutableRawPointer?
private typealias ManagerFn = @convention(c) (UnsafeMutableRawPointer?) -> Void
private typealias QueryFn = @convention(c) (UnsafeMutableRawPointer?, @escaping VoidBlock) -> Void
private typealias SetDictionaryBlockFn = @convention(c) (UnsafeMutableRawPointer?, @escaping DictionaryBlock) -> Void
private typealias SetVoidBlockFn = @convention(c) (UnsafeMutableRawPointer?, @escaping VoidBlock) -> Void
private typealias SourceFn = @convention(c) (UnsafeMutableRawPointer?) -> Void

/// The resolved entry points.
private struct NStatAPI {
    let create: CreateFn
    let destroy: ManagerFn
    let addTCP: ManagerFn
    let addUDP: ManagerFn
    let query: QueryFn
    let queryDescriptions: QueryFn
    let queryDescription: SourceFn
    let setCounts: SetDictionaryBlockFn
    let setDescription: SetDictionaryBlockFn
    let setRemoved: SetVoidBlockFn

    static func load(path: String) -> Result<NStatAPI, NetworkStatisticsClient.Failure> {
        guard let handle = dlopen(path, RTLD_LAZY) else { return .failure(.notLoaded) }
        func symbol<T>(_ name: String, as _: T.Type) -> T? {
            guard let pointer = dlsym(handle, name) else { return nil }
            return unsafeBitCast(pointer, to: T.self)
        }
        guard let create = symbol("NStatManagerCreate", as: CreateFn.self),
              let destroy = symbol("NStatManagerDestroy", as: ManagerFn.self),
              let addTCP = symbol("NStatManagerAddAllTCP", as: ManagerFn.self),
              let addUDP = symbol("NStatManagerAddAllUDP", as: ManagerFn.self),
              let query = symbol("NStatManagerQueryAllSources", as: QueryFn.self),
              let queryDescriptions = symbol("NStatManagerQueryAllSourcesDescriptions", as: QueryFn.self),
              let queryDescription = symbol("NStatSourceQueryDescription", as: SourceFn.self),
              let setCounts = symbol("NStatSourceSetCountsBlock", as: SetDictionaryBlockFn.self),
              let setDescription = symbol("NStatSourceSetDescriptionBlock", as: SetDictionaryBlockFn.self),
              let setRemoved = symbol("NStatSourceSetRemovedBlock", as: SetVoidBlockFn.self) else {
            return .failure(.changed)
        }
        return .success(NStatAPI(create: create, destroy: destroy, addTCP: addTCP, addUDP: addUDP, query: query,
                                 queryDescriptions: queryDescriptions, queryDescription: queryDescription,
                                 setCounts: setCounts, setDescription: setDescription, setRemoved: setRemoved))
    }
}

/// One flow as the kernel's network statistics last reported it: raw values, no interpretation.
/// Shared by the app (through `NStatFlowSource`) and the privileged helper.
public struct NetworkStatisticsFlow: Sendable, Equatable {
    /// Never reused within one client.
    public var id: UInt64
    public var pid: Int32
    public var effectivePid: Int32
    public var processName: String
    public var uniqueProcessID: UInt64
    /// "tcp", "udp" or "quic".
    public var provider: String
    /// `sockaddr_in` / `sockaddr_in6` bytes as delivered.
    public var localAddress: [UInt8]?
    public var remoteAddress: [UInt8]?
    public var interfaceIndex: UInt32
    public var interfaceName: String?
    public var tcpState: String?
    /// When the flow started, from the kernel's start time.
    public var startedAt: Date?
    public var rxBytes: UInt64
    public var txBytes: UInt64
    public var rxPackets: UInt64
    public var txPackets: UInt64
    /// "wifi", "wired" or "cellular" when every byte so far went over that medium.
    public var medium: String?
    /// The flow ended; these are its final counters and it is not reported again.
    public var isClosed: Bool

    public init(id: UInt64, pid: Int32, effectivePid: Int32, processName: String, uniqueProcessID: UInt64, provider: String,
                localAddress: [UInt8]? = nil, remoteAddress: [UInt8]? = nil, interfaceIndex: UInt32 = 0, interfaceName: String? = nil,
                tcpState: String? = nil, startedAt: Date? = nil, rxBytes: UInt64 = 0, txBytes: UInt64 = 0, rxPackets: UInt64 = 0,
                txPackets: UInt64 = 0, medium: String? = nil, isClosed: Bool = false) {
        self.id = id; self.pid = pid; self.effectivePid = effectivePid; self.processName = processName
        self.uniqueProcessID = uniqueProcessID; self.provider = provider; self.localAddress = localAddress
        self.remoteAddress = remoteAddress; self.interfaceIndex = interfaceIndex; self.interfaceName = interfaceName
        self.tcpState = tcpState; self.startedAt = startedAt; self.rxBytes = rxBytes; self.txBytes = txBytes
        self.rxPackets = rxPackets; self.txPackets = txPackets; self.medium = medium; self.isClosed = isClosed
    }
}

/// The kernel's per-flow network statistics (the interface `nettop` uses), read in-process.
///
/// Run by the app it sees the user's own kernel-socket flows; run by the privileged helper as
/// root it sees every account's. A flow that opens and closes between two polls is still reported
/// once, with its final counters. Entries are keyed by an id captured in the callbacks, never by
/// the framework's source address, which it reuses after freeing a closed source.
public final class NetworkStatisticsClient: @unchecked Sendable {
    public static let frameworkPath = "/System/Library/PrivateFrameworks/NetworkStatistics.framework/NetworkStatistics"

    /// Why a poll returned nothing.
    public enum Failure: Error, Sendable, Equatable {
        case notLoaded
        case changed
        case refused
        case timedOut(seconds: Int)
    }

    private struct Entry {
        var id: UInt64
        var pid: Int32?
        var epid: Int32?
        var processName: String?
        var uniqueProcessID: UInt64?
        var provider: String?
        var local: [UInt8]?
        var remote: [UInt8]?
        var interfaceIndex: UInt32?
        var interfaceName: String?
        var tcpState: String?
        var startedAt: Date?
        var rx: UInt64 = 0, tx: UInt64 = 0, rxp: UInt64 = 0, txp: UInt64 = 0
        var medium: String?
        var closed = false
        var closedPollsWithoutMetadata = 0

        var flow: NetworkStatisticsFlow? {
            guard let pid, let provider else { return nil }
            return NetworkStatisticsFlow(id: id, pid: pid, effectivePid: epid ?? pid, processName: processName ?? "",
                                         uniqueProcessID: uniqueProcessID ?? 0, provider: provider, localAddress: local,
                                         remoteAddress: remote, interfaceIndex: interfaceIndex ?? 0, interfaceName: interfaceName,
                                         tcpState: tcpState, startedAt: startedAt, rxBytes: rx, txBytes: tx, rxPackets: rxp,
                                         txPackets: txp, medium: medium, isClosed: closed)
        }
    }

    private struct State {
        var entries: [UInt64: Entry] = [:]
        var nextID: UInt64 = 1
        var interfaceNames: [UInt32: String] = [:]
        var polls = 0
    }

    /// Descriptions (TCP state, interface) are refreshed on the first poll and then every this many polls;
    /// a new flow's description is asked for as soon as it appears.
    private let descriptionRefreshEvery = 5

    private let api: NStatAPI?
    private let loadError: Failure?
    private let queue = DispatchQueue(label: "sightglass.network.nstat", qos: .utility)
    private let state = Mutex(State())
    private let managerBox = Mutex<UInt>(0)
    private let queryTimeout: Double
    private let timebase: (numer: UInt64, denom: UInt64)

    /// Opens the statistics interface and subscribes to every TCP and UDP flow.
    public init(frameworkPath: String = NetworkStatisticsClient.frameworkPath, queryTimeout: Double = 3) {
        self.queryTimeout = queryTimeout
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        timebase = (UInt64(max(info.numer, 1)), UInt64(max(info.denom, 1)))
        switch NStatAPI.load(path: frameworkPath) {
        case .failure(let error): api = nil; loadError = error
        case .success(let loaded): api = loaded; loadError = nil
        }
        guard let api else { return }
        let created = api.create(kCFAllocatorDefault, queue) { [weak self] source, _ in
            guard let self, let source else { return }
            self.attach(source)
        }
        guard let created else { return }
        managerBox.withLock { $0 = UInt(bitPattern: created) }
        receiveBufferBytes = Self.enlargeReceiveBuffer()
        api.addTCP(created)
        api.addUDP(created)
    }

    /// The statistics socket's receive buffer after enlarging it, in bytes; nil when it was not found.
    public private(set) var receiveBufferBytes: Int?

    /// The kernel gives a statistics client an 8 KB receive buffer (`net.stats.recvspace`). A poll
    /// answers with one message per flow, and a "flow added" or "flow ended" message that arrives
    /// while the buffer is full can be dropped, with that flow's bytes. So the client's own socket is
    /// found among this process's descriptors and its buffer raised, as Apple's newer manager does
    /// (`setRcvBufsize:`). A hardening step: no drop was attributed to the small buffer in testing.
    static func enlargeReceiveBuffer() -> Int? {
        let pid = getpid()
        let stride = MemoryLayout<proc_fdinfo>.stride
        let needed = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard needed > 0 else { return nil }
        var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(needed) / stride + 32)
        let got = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &fds, Int32(fds.count * stride))
        guard got > 0 else { return nil }
        var info = socket_fdinfo()
        let size = Int32(MemoryLayout<socket_fdinfo>.size)
        var result: Int?
        for f in 0..<(Int(got) / stride) where fds[f].proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) {
            guard proc_pidfdinfo(pid, fds[f].proc_fd, PROC_PIDFDSOCKETINFO, &info, size) == size,
                  info.psi.soi_kind == Int32(SOCKINFO_KERN_CTL) else { continue }
            let name = withUnsafeBytes(of: info.psi.soi_proto.pri_kern_ctl.kcsi_name) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            guard name == "com.apple.network.statistics" else { continue }
            let fd = fds[f].proc_fd
            for wanted: Int32 in [4 << 20, 2 << 20, 1 << 20, 512 << 10, 256 << 10] {
                var value = wanted
                if setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &value, socklen_t(MemoryLayout<Int32>.size)) == 0 { break }
            }
            var current: Int32 = 0
            var length = socklen_t(MemoryLayout<Int32>.size)
            if getsockopt(fd, SOL_SOCKET, SO_RCVBUF, &current, &length) == 0 { result = max(result ?? 0, Int(current)) }
        }
        return result
    }


    deinit {
        let pointer = managerBox.withLock { $0 }
        if let api, let raw = UnsafeMutableRawPointer(bitPattern: pointer) {
            api.destroy(raw)
        }
    }

    private func attach(_ source: UnsafeMutableRawPointer) {
        guard let api else { return }
        let key = state.withLock { s -> UInt64 in
            let id = s.nextID
            s.nextID += 1
            s.entries[id] = Entry(id: id)
            return id
        }
        api.setDescription(source) { [weak self] dictionary in
            guard let self, let dictionary else { return }
            self.update(key: key, with: dictionary as NSDictionary, counts: false)
        }
        api.setCounts(source) { [weak self] dictionary in
            guard let self, let dictionary else { return }
            self.update(key: key, with: dictionary as NSDictionary, counts: true)
        }
        api.setRemoved(source) { [weak self] in
            self?.state.withLock { s in s.entries[key]?.closed = true }
        }
        api.queryDescription(source)
    }

    private func update(key: UInt64, with d: NSDictionary, counts: Bool) {
        func number(_ name: String) -> NSNumber? { d[name] as? NSNumber }
        func bytes(_ name: String) -> [UInt8]? { (d[name] as? Data).map { Array($0) } }
        let provider = (d["provider"] as? String)?.lowercased()
        let index = number("interface")?.uint32Value
        let started: Date? = number("startAbsoluteTime").map { start in
            let now = mach_absolute_time()
            let ticks = now >= start.uint64Value ? now - start.uint64Value : 0
            return Date().addingTimeInterval(-Double(ticks) * Double(timebase.numer) / Double(timebase.denom) / 1e9)
        }
        let hasCounts = counts && number("rxBytes") != nil
        state.withLock { s in
            guard var e = s.entries[key] else { return }
            if let pid = number("processID")?.int32Value { e.pid = pid }
            if let epid = number("epid")?.int32Value { e.epid = epid }
            if let name = d["processName"] as? String { e.processName = name }
            if let upid = number("uniqueProcessID")?.uint64Value { e.uniqueProcessID = upid }
            if let provider { e.provider = provider }
            if let local = bytes("localAddress") { e.local = local }
            if let remote = bytes("remoteAddress") { e.remote = remote }
            if let state = d["TCPState"] as? String { e.tcpState = state }
            if let started, e.startedAt == nil { e.startedAt = started }
            if let index {
                e.interfaceIndex = index
                if index == 0 {
                    e.interfaceName = nil
                } else if let cached = s.interfaceNames[index] {
                    e.interfaceName = cached
                } else {
                    var buffer = [CChar](repeating: 0, count: Int(IF_NAMESIZE) + 1)
                    if if_indextoname(index, &buffer) != nil {
                        let resolved = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
                        s.interfaceNames[index] = resolved
                        e.interfaceName = resolved
                    }
                }
            }
            if hasCounts {
                e.rx = number("rxBytes")?.uint64Value ?? 0
                e.tx = number("txBytes")?.uint64Value ?? 0
                e.rxp = number("rxPackets")?.uint64Value ?? 0
                e.txp = number("txPackets")?.uint64Value ?? 0
                let total = e.rx + e.tx
                let media: [(String, String, String)] = [("wifi", "rxWiFiBytes", "txWiFiBytes"), ("wired", "rxWiredBytes", "txWiredBytes"),
                                                         ("cellular", "rxCellularBytes", "txCellularBytes")]
                e.medium = total == 0 ? nil : media.first { m in
                    (number(m.1)?.uint64Value ?? 0) + (number(m.2)?.uint64Value ?? 0) == total
                }?.0
            }
            s.entries[key] = e
        }
    }

    /// Asks the kernel for every flow's counters and returns them, with the flows that ended
    /// since the last poll marked closed (those are then forgotten).
    public func poll() -> Result<[NetworkStatisticsFlow], Failure> {
        if let loadError { return .failure(loadError) }
        let raw = managerBox.withLock { $0 }
        guard let api, let manager = UnsafeMutableRawPointer(bitPattern: raw) else { return .failure(.refused) }
        let refresh = state.withLock { s -> Bool in
            defer { s.polls += 1 }
            return s.polls % descriptionRefreshEvery == 0
        }
        if refresh {
            let described = DispatchSemaphore(value: 0)
            api.queryDescriptions(manager) { described.signal() }
            guard described.wait(timeout: .now() + queryTimeout) == .success else { return .failure(.timedOut(seconds: Int(queryTimeout))) }
        }
        let done = DispatchSemaphore(value: 0)
        api.query(manager) { done.signal() }
        guard done.wait(timeout: .now() + queryTimeout) == .success else { return .failure(.timedOut(seconds: Int(queryTimeout))) }
        let flows: [NetworkStatisticsFlow] = state.withLock { s in
            var out: [NetworkStatisticsFlow] = []
            out.reserveCapacity(s.entries.count)
            var closedKeys: [UInt64] = []
            for (key, entry) in s.entries {
                guard let flow = entry.flow else {
                    // A flow that closed before its first counts arrived: wait a few polls for them
                    // rather than dropping its bytes.
                    if entry.closed {
                        s.entries[key]?.closedPollsWithoutMetadata += 1
                        if entry.closedPollsWithoutMetadata >= 3 { closedKeys.append(key) }
                    }
                    continue
                }
                if entry.closed { closedKeys.append(key) }
                out.append(flow)
            }
            for key in closedKeys { s.entries[key] = nil }
            return out
        }
        return .success(flows.sorted { $0.id < $1.id })
    }
}
