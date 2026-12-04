import Darwin
import Foundation
import Synchronization

/// Runs a tool's own command and hands its output over line by line, for commands a person
/// started and wants to watch (`brew upgrade`). The quiet variables of `SystemCommandRunner` apply.
public enum CommandStream {
    /// Cuts the complete lines off the front of `buffer` and leaves the unfinished last line in it.
    static func takeLines(_ buffer: inout Data) -> [String] {
        guard let last = buffer.lastIndex(of: 0x0A) else { return [] }
        let complete = Data(buffer[buffer.startIndex..<last])
        let rest = Data(buffer[buffer.index(after: last)...])
        buffer = rest
        return complete.split(separator: 0x0A, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
    }

    /// What `run` has seen of one command so far.
    private struct Progress {
        /// Output read and not yet handed over as lines.
        var buffer = Data()
        /// The exit status, once the command has exited.
        var status: Int32?
        /// True once the output has been read to its end.
        var ended = false
        /// True once the status has been returned.
        var finished = false
    }

    /// Seconds to wait for the end of the output after the command has exited.
    static let outputGrace: Double = 2

    /// Runs `command` and calls `onLine` for each line of standard output and standard error.
    /// Returns the exit status, or -1 when the command could not start.
    public static func run(_ command: ToolCommand, onLine: @escaping @Sendable (String) -> Void) async -> Int32 {
        await withCheckedContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: command.executable)
            process.arguments = command.arguments
            var environment = ProcessInfo.processInfo.environment
            let base = ["/usr/bin", "/bin", "/usr/sbin", "/sbin", "/opt/homebrew/bin", "/usr/local/bin"]
            environment["PATH"] = (command.searchPath + [(command.executable as NSString).deletingLastPathComponent] + base).joined(separator: ":")
            environment.merge(SystemCommandRunner.quietVariables) { _, quiet in quiet }
            process.environment = environment
            process.standardInput = FileHandle.nullDevice
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            // Bytes, not text: a read can end in the middle of a character, which is decoded only
            // once its line is complete.
            let progress = Mutex(Progress())
            // Hands over the unfinished last line and the status, once: when the output has ended and the
            // command has exited, or (`force`) when waiting for the end of the output is given up.
            let finish: @Sendable (Bool) -> Void = { force in
                let result: (tail: Data, status: Int32)? = progress.withLock { p in
                    guard !p.finished, let status = p.status, p.ended || force else { return nil }
                    p.finished = true
                    return (p.buffer, status)
                }
                guard let result else { return }
                pipe.fileHandleForReading.readabilityHandler = nil
                let tail = String(decoding: result.tail, as: UTF8.self)
                for line in tail.components(separatedBy: "\n") where !line.isEmpty { onLine(line) }
                continuation.resume(returning: result.status)
            }
            // Everything is read here, in order, up to the end of the output: reading the rest in the
            // termination handler could hand over the last line before lines this handler still held.
            pipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                guard !data.isEmpty else {
                    handle.readabilityHandler = nil
                    progress.withLock { $0.ended = true }
                    finish(false)
                    return
                }
                let lines: [String] = progress.withLock { p in
                    guard !p.finished else { return [] }
                    p.buffer.append(data)
                    return CommandStream.takeLines(&p.buffer)
                }
                for line in lines { onLine(line) }
            }
            process.terminationHandler = { p in
                let ended: Bool = progress.withLock { state in
                    state.status = p.terminationStatus
                    return state.ended
                }
                if ended {
                    finish(false)
                } else {
                    // A process the command left behind can hold the output open; the status does not wait for it.
                    DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + CommandStream.outputGrace) { finish(true) }
                }
            }
            do {
                try process.run()
            } catch {
                pipe.fileHandleForReading.readabilityHandler = nil
                onLine("Could not start \(command.executable): \(error)")
                continuation.resume(returning: -1)
            }
        }
    }
}
