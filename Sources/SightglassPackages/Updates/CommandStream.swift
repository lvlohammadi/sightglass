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
            let pending = Mutex(Data())
            pipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                guard !data.isEmpty else { return }
                let lines: [String] = pending.withLock { buffer in
                    buffer.append(data)
                    return CommandStream.takeLines(&buffer)
                }
                for line in lines { onLine(line) }
            }
            process.terminationHandler = { p in
                pipe.fileHandleForReading.readabilityHandler = nil
                let rest = pipe.fileHandleForReading.readDataToEndOfFile()
                let bytes: Data = pending.withLock { buffer in
                    buffer.append(rest)
                    return buffer
                }
                let tail = String(decoding: bytes, as: UTF8.self)
                for line in tail.components(separatedBy: "\n") where !line.isEmpty { onLine(line) }
                continuation.resume(returning: p.terminationStatus)
            }
            do {
                try process.run()
            } catch {
                onLine("Could not start \(command.executable): \(error)")
                continuation.resume(returning: -1)
            }
        }
    }
}
