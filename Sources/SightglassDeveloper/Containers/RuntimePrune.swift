import Foundation
import Synchronization

/// What a runtime's own prune command removes.
public enum PruneKind: String, Sendable, Codable, CaseIterable {
    /// Images no container uses.
    case images
    /// Stopped containers.
    case containers
    /// Volumes no container uses (anonymous ones, as the runtime decides).
    case volumes
    /// The builder's cache.
    case buildCache

    /// The category's name in `RuntimeDisk`.
    public var title: String {
        switch self {
        case .images: "Images"
        case .containers: "Containers"
        case .volumes: "Local volumes"
        case .buildCache: "Build cache"
        }
    }
}

/// The exact prune command for one runtime: the docker command line against that runtime's socket.
/// Sightglass never prunes through the API: the runtime's own command decides what goes.
public struct PruneCommand: Sendable, Equatable {
    /// The docker executable.
    public var executable: String
    /// Its arguments, `-H unix://…` first.
    public var arguments: [String]

    /// A command.
    public init(executable: String, arguments: [String]) { self.executable = executable; self.arguments = arguments }

    /// The command for `kind` on the runtime at `socketPath`. `filters` (`label=…`) narrow what
    /// goes; the app passes none, tests pass a label only their own throwaway objects carry.
    public static func make(_ kind: PruneKind, socketPath: String, docker: String, filters: [String] = []) -> PruneCommand {
        let what: [String] = switch kind {
        case .images: ["image", "prune", "--all", "--force"]
        case .containers: ["container", "prune", "--force"]
        case .volumes: ["volume", "prune", "--force"]
        case .buildCache: ["builder", "prune", "--force"]
        }
        return PruneCommand(executable: docker, arguments: ["-H", "unix://" + socketPath] + what + filters.flatMap { ["--filter", $0] })
    }

    /// As typed in a terminal.
    public var displayString: String {
        ([executable] + arguments).map { w in
            w.allSatisfy { $0.isLetter || $0.isNumber || "-_./=:@+,".contains($0) } ? w : "'" + w.replacingOccurrences(of: "'", with: "'\\''") + "'"
        }.joined(separator: " ")
    }
}

/// Runs a command and hands each line of its output (standard output and error) to `line` as
/// it arrives. Returns the exit status.
public enum StreamingCommand {
    public static func run(_ executable: String, _ arguments: [String], environment: [String: String]? = nil,
                           line: @escaping @Sendable (String) -> Void) async throws -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if let environment { process.environment = environment }
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice
        let pending = Mutex(Data())
        pipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            let lines: [String] = pending.withLock { buffer in
                if chunk.isEmpty { defer { buffer.removeAll() }; return buffer.isEmpty ? [] : [String(decoding: buffer, as: UTF8.self)] }
                buffer.append(chunk)
                var out: [String] = []
                while let newline = buffer.firstIndex(of: 0x0A) {
                    out.append(String(decoding: buffer[buffer.startIndex..<newline], as: UTF8.self))
                    buffer.removeSubrange(buffer.startIndex...newline)
                }
                return out
            }
            lines.forEach(line)
            if chunk.isEmpty { handle.readabilityHandler = nil }
        }
        return try await withCheckedThrowingContinuation { continuation in
            process.terminationHandler = { p in
                // Whatever is still in the pipe arrives before the status.
                let rest = pipe.fileHandleForReading.readDataToEndOfFile()
                pipe.fileHandleForReading.readabilityHandler = nil
                let tail = pending.withLock { buffer -> Data in defer { buffer.removeAll() }; return buffer + rest }
                String(decoding: tail, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: true).forEach { line(String($0)) }
                continuation.resume(returning: p.terminationStatus)
            }
            do { try process.run() } catch { continuation.resume(throwing: error) }
        }
    }
}
