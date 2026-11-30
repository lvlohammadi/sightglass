import Darwin
import Foundation
import SightglassEngine
import SightglassHelperKit

/// Per-flow byte counters from the kernel's network statistics, read in-process without root.
///
/// What it covers on macOS 27.2.1, for an unprivileged and unentitled process:
/// - TCP and UDP flows that use kernel sockets, of processes run by the same user.
/// - A flow that opens and closes between two polls is still reported once, with its final counters.
///
/// What it does not cover: other users' and root's processes (the optional helper reads those,
/// see `HelperNetworkSource`); flows carried by Network.framework's own user-space stack; QUIC as a
/// separate kind; host names. The reading itself is `NetworkStatisticsClient`, shared with the helper.
public final class NStatFlowSource: FlowSource, @unchecked Sendable {
    /// Default location of the private framework.
    public static let frameworkPath = NetworkStatisticsClient.frameworkPath

    private let client: NetworkStatisticsClient

    /// Opens the statistics interface and subscribes to every TCP and UDP flow.
    public init(frameworkPath: String = NStatFlowSource.frameworkPath, queryTimeout: Double = 3) {
        client = NetworkStatisticsClient(frameworkPath: frameworkPath, queryTimeout: queryTimeout)
    }

    /// The statistics socket's receive buffer after enlarging it, in bytes; nil when it was not found.
    public var receiveBufferBytes: Int? { client.receiveBufferBytes }

    public func poll() -> Reading<FlowBatch> {
        switch client.poll() {
        case .failure(let failure): return .unavailable(Self.reason(failure))
        case .success(let flows):
            return .measured(FlowBatch(observations: flows.map(Self.observation), takenAt: Date(), monotonic: SystemClock().now()))
        }
    }

    static func reason(_ failure: NetworkStatisticsClient.Failure) -> String {
        switch failure {
        case .notLoaded: String(localized: "The system network statistics interface could not be loaded on this macOS", bundle: .sightglass)
        case .changed: String(localized: "The system network statistics interface changed in this macOS release", bundle: .sightglass)
        case .refused: String(localized: "The system network statistics interface refused a client", bundle: .sightglass)
        case .timedOut(let s): String(localized: "The system network statistics interface did not answer within \(s) s", bundle: .sightglass)
        }
    }

    static func transport(_ provider: String) -> TransportProtocol {
        provider == "udp" ? .udp : provider == "quic" ? .quic : .tcp
    }

    static func observation(_ f: NetworkStatisticsFlow) -> FlowObservation {
        FlowObservation(
            id: FlowID(f.id),
            metadata: FlowMetadata(pid: f.pid, effectivePid: f.effectivePid, processName: f.processName, uniqueProcessID: f.uniqueProcessID,
                                   transport: transport(f.provider),
                                   local: f.localAddress.flatMap { FlowEndpoint(sockaddr: $0) } ?? FlowEndpoint(address: nil, port: 0),
                                   remote: f.remoteAddress.flatMap { FlowEndpoint(sockaddr: $0) } ?? FlowEndpoint(address: nil, port: 0),
                                   interfaceIndex: f.interfaceIndex, interfaceName: f.interfaceName, tcpState: f.tcpState,
                                   startedAt: f.startedAt, medium: f.medium.flatMap(FlowMedium.init(rawValue:))),
            counters: FlowCounters(rxBytes: f.rxBytes, txBytes: f.txBytes, rxPackets: f.rxPackets, txPackets: f.txPackets),
            isClosed: f.isClosed)
    }
}
