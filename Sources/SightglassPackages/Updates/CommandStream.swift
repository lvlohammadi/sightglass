import Darwin
import Foundation
import Synchronization

/// Runs a tool's own command and hands its output over line by line, for commands a person
/// started and wants to watch (`brew upgrade`). The quiet variables of `SystemCommandRunner` apply.
public enum CommandStream {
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
            let pending = Mutex("")
            pipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                guard !data.isEmpty else { return }
                let lines: [String] = pending.withLock { buffer in
                    buffer += String(decoding: data, as: UTF8.self)
                    var parts = buffer.components(separatedBy: "\n")
                    buffer = parts.removeLast()
                    return parts
                }
                for line in lines { onLine(line) }
            }
            process.terminationHandler = { p in
                pipe.fileHandleForReading.readabilityHandler = nil
                let rest = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                let tail = pending.withLock { $0 } + rest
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
