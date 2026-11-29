import Foundation

/// The result of one external command, with wall-clock times of its start and end so a
/// reading can be placed against Sightglass's own sampling window.
public struct CommandResult: Sendable {
    public var output: String
    public var error: String
    public var status: Int32
    /// Seconds since 1970, taken just before launch and just after exit.
    public var started: Double
    public var ended: Double
    public var midpoint: Double { (started + ended) / 2 }
}

/// A command started now and collected later, so several reference tools can run in the
/// same window as Sightglass.
public final class RunningCommand: @unchecked Sendable {
    private let process = Process()
    private let out = Pipe()
    private let err = Pipe()
    private let group = DispatchGroup()
    private var outData = Data()
    private var errData = Data()
    private var launched = false
    public let started: Double

    public init(_ executable: String, _ arguments: [String], environment: [String: String]? = nil) {
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = out
        process.standardError = err
        process.standardInput = FileHandle.nullDevice
        if let environment { process.environment = environment }
        started = Clock.wall()
        do {
            try process.run()
            launched = true
        } catch {
            errData = Data("could not start \(executable): \(error)".utf8)
            return
        }
        group.enter()
        DispatchQueue.global().async { [self] in
            outData = out.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        group.enter()
        DispatchQueue.global().async { [self] in
            errData = err.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
    }

    public var pid: Int32 { process.processIdentifier }

    /// Waits for exit, killing the process after `timeout` seconds.
    public func wait(timeout: Double = 120) -> CommandResult {
        guard launched else {
            // The process never started: report it as a failed command instead of asking it for a status.
            return CommandResult(output: "", error: String(decoding: errData, as: UTF8.self), status: -2, started: started, ended: Clock.wall())
        }
        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning, Date() < deadline { usleep(2_000) }
        if process.isRunning { process.terminate() }
        process.waitUntilExit()
        let ended = Clock.wall()
        _ = group.wait(timeout: .now() + 5)
        return CommandResult(output: String(decoding: outData, as: UTF8.self),
                             error: String(decoding: errData, as: UTF8.self),
                             status: process.isRunning ? -1 : process.terminationStatus,
                             started: started, ended: ended)
    }
}

public enum Shell {
    public static func run(_ executable: String, _ arguments: [String], timeout: Double = 120) -> CommandResult {
        RunningCommand(executable, arguments).wait(timeout: timeout)
    }
}

public enum Clock {
    /// Wall-clock seconds since 1970 with microsecond resolution; the same clock as the
    /// `timestamp` Sightglass writes into its JSON.
    public static func wall() -> Double {
        var tv = timeval()
        gettimeofday(&tv, nil)
        return Double(tv.tv_sec) + Double(tv.tv_usec) / 1e6
    }
}
