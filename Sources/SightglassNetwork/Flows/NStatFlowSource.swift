import Darwin
import Dispatch
import Foundation
import SightglassEngine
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

    static func load(path: String) -> Result<NStatAPI, SourceError> {
        guard let handle = dlopen(path, RTLD_LAZY) else {
            return .failure(SourceError("The system network statistics interface could not be loaded on this macOS"))
        }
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
            return .failure(SourceError("The system network statistics interface changed in this macOS release"))
        }
        return .success(NStatAPI(create: create, destroy: destroy, addTCP: addTCP, addUDP: addUDP, query: query,
                                 queryDescriptions: queryDescriptions, queryDescription: queryDescription,
                                 setCounts: setCounts, setDescription: setDescription, setRemoved: setRemoved))
    }
}

/// Per-flow byte counters from the kernel's network statistics, read in-process without root.
///
/// What it covers on macOS 27.2.1, for an unprivileged and unentitled process:
/// - TCP and UDP flows that use kernel sockets, of processes run by the same user.
/// - A flow that opens and closes between two polls is still reported once, with its final counters.
///
/// What it does not cover: other users' and root's processes; flows carried by Network.framework's
/// own user-space stack (they never reach this client); QUIC as a separate kind; host names.
public final class NStatFlowSource: FlowSource, @unchecked Sendable {
    /// Default location of the private framework.
    public static let frameworkPath = "/System/Library/PrivateFrameworks/NetworkStatistics.framework/NetworkStatistics"

    /// What is known about a flow so far. Description and counts dictionaries arrive separately;
    /// each fills in the fields it carries.
    private struct Entry {
        var id: FlowID
        var pid: Int32?
        var epid: Int32?
        var processName: String?
        var uniqueProcessID: UInt64?
        var transport: TransportProtocol?
        var local: FlowEndpoint?
        var remote: FlowEndpoint?
        var interfaceIndex: UInt32?
        var interfaceName: String?
        var tcpState: String?
        var startedAt: Date?
        var counters: FlowCounters = .zero
        var medium: FlowMedium?
        var closed = false

        var metadata: FlowMetadata? {
            guard let pid, let transport else { return nil }
            return FlowMetadata(pid: pid, effectivePid: epid ?? pid, processName: processName ?? "",
                                uniqueProcessID: uniqueProcessID ?? 0, transport: transport,
                                local: local ?? FlowEndpoint(address: nil, port: 0),
                                remote: remote ?? FlowEndpoint(address: nil, port: 0),
                                interfaceIndex: interfaceIndex ?? 0, interfaceName: interfaceName,
                                tcpState: tcpState, startedAt: startedAt, medium: medium)
        }
    }

    private struct State {
        var entries: [UInt: Entry] = [:]
        var nextID: UInt64 = 1
        var interfaceNames: [UInt32: String] = [:]
        var polls = 0
    }

    /// Descriptions (TCP state, interface) are refreshed on the first poll and then every this many polls;
    /// a new flow's description is asked for as soon as it appears.
    private let descriptionRefreshEvery = 5

    private let api: NStatAPI?
    private let loadError: SourceError?
    private let queue = DispatchQueue(label: "sightglass.network.nstat", qos: .utility)
    private let state = Mutex(State())
    private let managerBox = Mutex<UInt>(0)
    private let queryTimeout: Double
    private let timebase: (numer: UInt64, denom: UInt64)

    /// Opens the statistics interface and subscribes to every TCP and UDP flow.
    /// - Parameters:
    ///   - frameworkPath: where the private framework lives; a wrong path makes every poll unavailable.
    ///   - queryTimeout: how long a poll waits for the kernel's answer.
    public init(frameworkPath: String = NStatFlowSource.frameworkPath, queryTimeout: Double = 3) {
        self.queryTimeout = queryTimeout
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        timebase = (UInt64(max(info.numer, 1)), UInt64(max(info.denom, 1)))
        switch NStatAPI.load(path: frameworkPath) {
        case .failure(let error):
            api = nil; loadError = error
        case .success(let loaded):
            api = loaded; loadError = nil
        }
        guard let api else { return }
        let created = api.create(kCFAllocatorDefault, queue) { [weak self] source, _ in
            guard let self, let source else { return }
            self.attach(source)
        }
        guard let created else {
            // `manager` stays 0; every poll reports the failure.
            return
        }
        // The closure above captured self, so the manager's address is stored through a lock.
        managerBox.withLock { $0 = UInt(bitPattern: created) }
        api.addTCP(created)
        api.addUDP(created)
    }


    deinit {
        let pointer = managerBox.withLock { $0 }
        if let api, let raw = UnsafeMutableRawPointer(bitPattern: pointer) {
            api.destroy(raw)
        }
    }

    private func attach(_ source: UnsafeMutableRawPointer) {
        guard let api else { return }
        let key = UInt(bitPattern: source)
        state.withLock { s in
            if s.entries[key] == nil {
                s.entries[key] = Entry(id: FlowID(s.nextID))
                s.nextID += 1
            }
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

    private func update(key: UInt, with d: NSDictionary, counts: Bool) {
        func number(_ name: String) -> NSNumber? { d[name] as? NSNumber }
        func endpoint(_ name: String) -> FlowEndpoint? { (d[name] as? Data).flatMap { FlowEndpoint(sockaddr: Array($0)) } }
        let provider = (d["provider"] as? String)?.lowercased()
        let transport: TransportProtocol? = provider.map { $0 == "udp" ? .udp : $0 == "quic" ? .quic : .tcp }
        let index = number("interface")?.uint32Value
        let started: Date? = number("startAbsoluteTime").map { start in
            let now = mach_absolute_time()
            let ticks = now >= start.uint64Value ? now - start.uint64Value : 0
            return Date().addingTimeInterval(-Double(ticks) * Double(timebase.numer) / Double(timebase.denom) / 1e9)
        }
        let counters: FlowCounters? = counts && number("rxBytes") != nil ? FlowCounters(
            rxBytes: number("rxBytes")?.uint64Value ?? 0, txBytes: number("txBytes")?.uint64Value ?? 0,
            rxPackets: number("rxPackets")?.uint64Value ?? 0, txPackets: number("txPackets")?.uint64Value ?? 0) : nil
        state.withLock { s in
            guard var e = s.entries[key] else { return }
            if let pid = number("processID")?.int32Value { e.pid = pid }
            if let epid = number("epid")?.int32Value { e.epid = epid }
            if let name = d["processName"] as? String { e.processName = name }
            if let upid = number("uniqueProcessID")?.uint64Value { e.uniqueProcessID = upid }
            if let transport { e.transport = transport }
            if let local = endpoint("localAddress") { e.local = local }
            if let remote = endpoint("remoteAddress") { e.remote = remote }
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
            if let counters {
                e.counters = counters
                let total = counters.rxBytes + counters.txBytes
                let media: [(FlowMedium, String, String)] = [(.wifi, "rxWiFiBytes", "txWiFiBytes"),
                                                             (.wired, "rxWiredBytes", "txWiredBytes"),
                                                             (.cellular, "rxCellularBytes", "txCellularBytes")]
                e.medium = total == 0 ? nil : media.first { m in
                    (number(m.1)?.uint64Value ?? 0) + (number(m.2)?.uint64Value ?? 0) == total
                }?.0
            }
            s.entries[key] = e
        }
    }

    /// Asks the kernel for every flow's counters and returns them, with the flows that ended
    /// since the last poll marked closed (those are then forgotten).
    public func poll() -> Reading<FlowBatch> {
        if let loadError { return .unavailable(loadError.message) }
        let raw = managerBox.withLock { $0 }
        guard let api, let manager = UnsafeMutableRawPointer(bitPattern: raw) else {
            return .unavailable("The system network statistics interface refused a client")
        }
        let refresh = state.withLock { s -> Bool in
            defer { s.polls += 1 }
            return s.polls % descriptionRefreshEvery == 0
        }
        if refresh {
            let described = DispatchSemaphore(value: 0)
            api.queryDescriptions(manager) { described.signal() }
            guard described.wait(timeout: .now() + queryTimeout) == .success else {
                return .unavailable("The system network statistics interface did not answer within \(Int(queryTimeout)) s")
            }
        }
        let done = DispatchSemaphore(value: 0)
        api.query(manager) { done.signal() }
        guard done.wait(timeout: .now() + queryTimeout) == .success else {
            return .unavailable("The system network statistics interface did not answer within \(Int(queryTimeout)) s")
        }
        let takenAt = Date()
        let monotonic = SystemClock().now()
        let observations: [FlowObservation] = state.withLock { s in
            var out: [FlowObservation] = []
            out.reserveCapacity(s.entries.count)
            var closedKeys: [UInt] = []
            for (key, entry) in s.entries {
                if entry.closed { closedKeys.append(key) }
                guard let metadata = entry.metadata else { continue }
                out.append(FlowObservation(id: entry.id, metadata: metadata, counters: entry.counters, isClosed: entry.closed))
            }
            for key in closedKeys { s.entries[key] = nil }
            return out
        }
        return .measured(FlowBatch(observations: observations.sorted { $0.id < $1.id }, takenAt: takenAt, monotonic: monotonic))
    }
}
