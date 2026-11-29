import Foundation
import SightglassEngine
import SystemConfiguration
import Synchronization

/// The engine's tunnel answer, from `TunnelDetector`: routes, interface flags, the primary
/// interface and the VPN services configured in System Settings. Traffic plays no part, so a
/// quiet VPN still reads as up.
///
/// Reading those inputs costs about 40 ms (the VPN service list and the route dump), so it is
/// not done every second: the answer is kept until macOS reports a network configuration
/// change (a VPN connecting, an interface or service changing its addresses), and re-read at
/// most every `refreshSeconds` otherwise, as a fallback.
public final class SystemTunnelSource: TunnelSource, @unchecked Sendable {
    private let cache = Mutex<(value: Reading<TunnelStatus>, readAt: MonotonicTime)?>(nil)
    private let stale = StaleFlag()
    private let refreshSeconds: Double
    private let inputs: @Sendable () -> TunnelInputs
    private var store: SCDynamicStore?

    /// - Parameters:
    ///   - refreshSeconds: the longest an answer is kept without a change notification.
    ///   - watchChanges: listen for network configuration changes (off in tests).
    public init(refreshSeconds: Double = 120, watchChanges: Bool = true,
                inputs: @escaping @Sendable () -> TunnelInputs = SystemTunnelSource.currentInputs) {
        self.refreshSeconds = refreshSeconds
        self.inputs = inputs
        if watchChanges { store = Self.watch(stale) }
    }

    deinit {
        if let store { SCDynamicStoreSetDispatchQueue(store, nil) }
    }

    public func readTunnel() -> Reading<TunnelStatus> {
        let now = SystemClock().now()
        let changed = stale.take()
        if !changed, let cached = cache.withLock({ $0 }), now.seconds(since: cached.readAt) < refreshSeconds {
            return cached.value
        }
        let value = Self.status(TunnelDetector.detect(inputs()))
        cache.withLock { $0 = (value, now) }
        return value
    }

    /// Marks the answer out of date, as a configuration change does.
    public func invalidate() { stale.mark() }

    /// The detector's state reduced to what the engine carries.
    public static func status(_ state: Reading<TunnelState>) -> Reading<TunnelStatus> {
        state.map { TunnelStatus(active: $0.active, interface: $0.interface, fullTunnel: $0.fullTunnel) }
    }

    /// The detector's inputs without the tunnel owners, which need a walk of every process.
    @Sendable public static func currentInputs() -> TunnelInputs {
        let flags = InterfaceFlags.all()
        let p2p = Set(flags.filter { $0.value & UInt32(IFF_POINTOPOINT) != 0 && $0.value & UInt32(IFF_UP) != 0 }.keys)
        return TunnelInputs(routes: RouteTable.current(), pointToPointInterfaces: p2p,
                            primaryInterface: LinkReader.primaryInterface(), vpnServices: TunnelDetector.vpnServices())
    }

    /// Network state keys whose change can move traffic into or out of a tunnel.
    static let watchedPatterns = [
        "State:/Network/Global/IPv[46]",
        "State:/Network/Interface/[^/]+/IPv[46]",
        "State:/Network/Service/[^/]+/IPv[46]",
        "State:/Network/Interface",
    ]

    private static func watch(_ flag: StaleFlag) -> SCDynamicStore? {
        var context = SCDynamicStoreContext(version: 0, info: Unmanaged.passUnretained(flag).toOpaque(),
                                            retain: nil, release: nil, copyDescription: nil)
        let callback: SCDynamicStoreCallBack = { _, _, info in
            guard let info else { return }
            Unmanaged<StaleFlag>.fromOpaque(info).takeUnretainedValue().mark()
        }
        guard let store = SCDynamicStoreCreate(nil, "Sightglass tunnel" as CFString, callback, &context) else { return nil }
        guard SCDynamicStoreSetNotificationKeys(store, nil, watchedPatterns as CFArray),
              SCDynamicStoreSetDispatchQueue(store, DispatchQueue(label: "Sightglass.tunnel", qos: .utility)) else { return nil }
        return store
    }
}

/// Set by the change notification, taken by the next read.
final class StaleFlag: Sendable {
    private let value = Mutex(false)
    func mark() { value.withLock { $0 = true } }
    /// Returns whether a change was reported since the last call, and clears it.
    func take() -> Bool { value.withLock { v in defer { v = false }; return v } }
}
