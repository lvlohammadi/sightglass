import Darwin
import Foundation
import SightglassHelperKit

// sightglass-helper: the optional privileged helper (PRD 7.10, 10, 11). Started by launchd as
// root, it answers three read-only questions over a Unix socket, about the processes the
// installing user cannot read (root's and other accounts'): their counters and working
// directories, the ports they listen on, and their network byte counters per interface
// (counters only, no addresses or traffic). It never writes outside its socket, signals
// nothing and runs nothing.
//
//   sightglass-helper --allowed-uid <uid>     (from the launchd plist the installer writes)
//   sightglass-helper --version

let version = "2"
let arguments = CommandLine.arguments

if arguments.contains("--version") {
    print("sightglass-helper \(version), protocol \(HelperProtocol.version)")
    exit(0)
}
guard let index = arguments.firstIndex(of: "--allowed-uid"), index + 1 < arguments.count,
      let allowed = UInt32(arguments[index + 1]) else {
    FileHandle.standardError.write(Data("usage: sightglass-helper --allowed-uid <uid>\n".utf8))
    exit(64)
}
guard getuid() == 0 else {
    FileHandle.standardError.write(Data("sightglass-helper: must run as root, from its launchd job\n".utf8))
    exit(77)
}

signal(SIGPIPE, SIG_IGN)
let listener: Int32
do {
    listener = try HelperSocket.listen(path: HelperProtocol.socketPath, ownerUID: allowed)
} catch {
    FileHandle.standardError.write(Data("sightglass-helper: cannot listen on \(HelperProtocol.socketPath): \(error)\n".utf8))
    exit(1)
}
// The flow client lives as long as the helper, so flows that open and close between two
// requests are still counted.
let statistics = NetworkStatisticsClient()
let network = HelperNetworkAccount(poll: { statistics.poll() })
let server = HelperServer(policy: CallerPolicy(allowedUID: allowed), signingIdentifier: CodeIdentity.signingIdentifier) { request, _ in
    HelperProcessReader.answer(request, helperVersion: version, network: network)
}
server.run(listener: listener)
