import Foundation
import SightglassEngine
import Synchronization

/// The engine's tunnel answer, from `TunnelDetector`: routes, interface flags, the primary
/// interface and the VPN services configured in System Settings. Traffic plays no part, so a
/// quiet VPN still reads as up. Read at most every few seconds; the vitals tier asks every second.
public final class SystemTunnelSource: TunnelSource, @unchecked Sendable {
    private let cache = Mutex<(value: Reading<TunnelStatus>, readAt: MonotonicTime)?>(nil)
    private let refreshSeconds: Double
    private let inputs: @Sendable () -> TunnelInputs

    public init(refreshSeconds: Double = 5, inputs: @escaping @Sendable () -> TunnelInputs = SystemTunnelSource.currentInputs) {
        self.refreshSeconds = refreshSeconds
        self.inputs = inputs
    }

    public func readTunnel() -> Reading<TunnelStatus> {
        let now = SystemClock().now()
        if let cached = cache.withLock({ $0 }), now.seconds(since: cached.readAt) < refreshSeconds { return cached.value }
        let value = Self.status(TunnelDetector.detect(inputs()))
        cache.withLock { $0 = (value, now) }
        return value
    }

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
}
