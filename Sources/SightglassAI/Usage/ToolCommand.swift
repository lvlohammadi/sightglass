import Foundation
import Synchronization
import SightglassEngine

/// What a tool's command printed.
public struct CommandOutput: Sendable, Equatable {
    /// Exit status; -1 when it was stopped for running too long.
    public var status: Int32
    /// Standard output, at most 4 MB. Never logged: it can name the account.
    public var stdout: Data

    /// An output.
    public init(status: Int32, stdout: Data) { self.status = status; self.stdout = stdout }
}

/// Runs a coding tool's own command. A protocol so tests replay recorded output.
public protocol ToolCommandRunning: Sendable {
    /// Runs `executable` with `arguments`, writing `input` to its standard input. Standard input is
    /// closed as soon as `done` says the output so far is complete (at once when `done` is nil),
    /// and the process is stopped after `timeout` seconds.
    func run(_ executable: String, _ arguments: [String], input: Data?, done: (@Sendable (Data) -> Bool)?, timeout: Double) async throws -> CommandOutput
}

/// Runs commands as child processes at background priority. Standard error is discarded, never read.
public struct ProcessCommandRunner: ToolCommandRunning {
    /// A runner.
    public init() {}

    public func run(_ executable: String, _ arguments: [String], input: Data?, done: (@Sendable (Data) -> Bool)?, timeout: Double) async throws -> CommandOutput {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.qualityOfService = .background
        process.standardError = FileHandle.nullDevice
        let out = Pipe(), inPipe = Pipe()
        process.standardOutput = out
        process.standardInput = inPipe
        var env = ProcessInfo.processInfo.environment
        env["NO_COLOR"] = "1"
        process.environment = env
        try process.run()
        let pid = process.processIdentifier
        setpriority(PRIO_PROCESS, id_t(pid), 10)

        let collected = Mutex(Data())
        let reader = Thread {
            let handle = out.fileHandleForReading
            while true {
                let chunk = handle.availableData
                if chunk.isEmpty { break }
                let full = collected.withLock { d -> Bool in
                    d.append(chunk)
                    return d.count > HTTPClientError.maximumBody
                }
                if full { break }
            }
        }
        reader.start()
        if let input { try? inPipe.fileHandleForWriting.write(contentsOf: input) }
        let clock = ContinuousClock()
        let start = clock.now
        var closed = false
        var closedAt = start
        while process.isRunning {
            let elapsed = (clock.now - start) / .seconds(1)
            if !closed, done.map({ check in check(collected.withLock { $0 }) }) ?? true {
                try? inPipe.fileHandleForWriting.close()
                closed = true
                closedAt = clock.now
            }
            // A server that keeps running after its input closed is stopped two seconds later.
            let lingering = closed && done != nil && (clock.now - closedAt) > .seconds(2)
            if elapsed >= timeout || lingering {
                if lingering {
                    process.terminate()
                    try? await Task.sleep(for: .milliseconds(200))
                    if process.isRunning { kill(pid, SIGKILL) }
                    break
                }
                process.terminate()                       // only ever the child started here
                try? await Task.sleep(for: .milliseconds(200))
                if process.isRunning { kill(pid, SIGKILL) }
                return CommandOutput(status: -1, stdout: collected.withLock { $0 })
            }
            try? await Task.sleep(for: .milliseconds(50))
        }
        if !closed { try? inPipe.fileHandleForWriting.close() }
        for _ in 0..<20 where reader.isExecuting { try? await Task.sleep(for: .milliseconds(10)) }
        let status: Int32 = process.isRunning ? -1 : process.terminationStatus
        return CommandOutput(status: status, stdout: collected.withLock { $0 })
    }
}

/// Finds a tool's executable in the usual install places, never through a shell.
public enum ToolLocator {
    /// Folders searched, in order, after `$PATH`.
    public static func candidates(home: String = NSHomeDirectory()) -> [String] {
        [home + "/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", home + "/.npm-global/bin", home + "/.bun/bin",
         home + "/.volta/bin", "/usr/bin"]
    }

    /// The first executable named `name`, or nil when the tool is not installed.
    public static func find(_ name: String, home: String = NSHomeDirectory(),
                            path: String? = ProcessInfo.processInfo.environment["PATH"]) -> String? {
        let fromPath = (path ?? "").split(separator: ":").map(String.init)
        for dir in fromPath + candidates(home: home) where !dir.isEmpty {
            let full = dir + "/" + name
            if FileManager.default.isExecutableFile(atPath: full) { return full }
        }
        return nil
    }
}
