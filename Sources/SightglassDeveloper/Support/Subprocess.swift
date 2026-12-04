import Darwin
import Foundation

/// What a finished child process left behind.
public struct CommandResult: Sendable, Equatable {
    /// Exit status, or the negated signal number when it was killed.
    public var status: Int32
    /// Standard output, up to the runner's limit.
    public var stdout: Data
    /// Standard error, up to 64 KB.
    public var stderr: Data
    /// True when the deadline passed and the child (and its process group) was killed.
    public var timedOut: Bool

    /// Builds a result, mostly for tests that stand in for a real command.
    public init(status: Int32, stdout: Data, stderr: Data = Data(), timedOut: Bool = false) {
        self.status = status; self.stdout = stdout; self.stderr = stderr; self.timedOut = timedOut
    }

    /// Standard output as UTF-8 text.
    public var output: String { String(decoding: stdout, as: UTF8.self) }
}

/// Runs a program to completion. A protocol so tests can answer without a real `git`.
public protocol CommandRunning: Sendable {
    /// Runs `executable` with `arguments` and returns when it exits or `timeout` passes.
    func run(_ executable: String, _ arguments: [String], environment: [String: String],
             directory: String?, timeout: Duration) throws -> CommandResult
}

/// A command could not be started.
public struct CommandError: Error, Sendable, Equatable, CustomStringConvertible {
    /// The reason in plain words.
    public var message: String
    /// An error with `message`.
    public init(_ message: String) { self.message = message }
    /// The message.
    public var description: String { message }
}

/// `posix_spawn` with pipes and a deadline. The child gets its own process
/// group, so a timeout kills anything it started as well. Standard input is
/// `/dev/null`, so nothing can wait for a prompt.
public struct SystemCommandRunner: CommandRunning {
    /// Output beyond this is drained and dropped, so a runaway child cannot fill memory.
    public var outputLimit: Int

    /// A runner keeping at most `outputLimit` bytes of output.
    public init(outputLimit: Int = 8 << 20) { self.outputLimit = outputLimit }

    /// Runs `executable`; see `CommandRunning`.
    public func run(_ executable: String, _ arguments: [String], environment: [String: String],
                    directory: String?, timeout: Duration) throws -> CommandResult {
        var outPipe: [Int32] = [-1, -1], errPipe: [Int32] = [-1, -1]
        guard pipe(&outPipe) == 0 else { throw CommandError("pipe failed: \(String(cString: strerror(errno)))") }
        guard pipe(&errPipe) == 0 else {
            close(outPipe[0]); close(outPipe[1])
            throw CommandError("pipe failed: \(String(cString: strerror(errno)))")
        }
        for fd in [outPipe[0], errPipe[0]] { _ = fcntl(fd, F_SETFD, FD_CLOEXEC) }

        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_adddup2(&actions, outPipe[1], 1)
        posix_spawn_file_actions_adddup2(&actions, errPipe[1], 2)
        posix_spawn_file_actions_addclose(&actions, outPipe[0])
        posix_spawn_file_actions_addclose(&actions, errPipe[0])
        if let directory { posix_spawn_file_actions_addchdir(&actions, directory) }

        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        // Own process group (pgid = child pid), and close every descriptor not named above.
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT))
        posix_spawnattr_setpgroup(&attributes, 0)

        let argv = CStringArray([executable] + arguments)
        let envp = CStringArray(environment.map { "\($0.key)=\($0.value)" })
        var pid: pid_t = 0
        let spawned = posix_spawn(&pid, executable, &actions, &attributes, argv.pointers, envp.pointers)
        close(outPipe[1]); close(errPipe[1])
        guard spawned == 0 else {
            close(outPipe[0]); close(errPipe[0])
            throw CommandError("Could not start \(executable): \(String(cString: strerror(spawned)))")
        }

        let deadline = ContinuousClock.now + timeout
        var out = Data(), err = Data()
        var open: [Int32] = [outPipe[0], errPipe[0]]
        var timedOut = false
        var buffer = [UInt8](repeating: 0, count: 65_536)

        while !open.isEmpty {
            let remaining = ContinuousClock.now.duration(to: deadline)
            if remaining <= .zero { timedOut = true; break }
            var fds = open.map { pollfd(fd: $0, events: Int16(POLLIN), revents: 0) }
            let ms = Int32(clamping: max(1, remaining.components.seconds * 1_000 + remaining.components.attoseconds / 1_000_000_000_000_000))
            let ready = poll(&fds, nfds_t(fds.count), ms)
            if ready < 0 {
                if errno == EINTR { continue }
                break
            }
            if ready == 0 { continue }
            for entry in fds where entry.revents != 0 {
                let n = read(entry.fd, &buffer, buffer.count)
                if n > 0 {
                    if entry.fd == outPipe[0] {
                        if out.count < outputLimit { out.append(contentsOf: buffer[0..<n]) }
                    } else if err.count < 65_536 {
                        err.append(contentsOf: buffer[0..<n])
                    }
                } else if n == 0 || (n < 0 && errno != EINTR && errno != EAGAIN) {
                    open.removeAll { $0 == entry.fd }
                }
            }
        }
        close(outPipe[0]); close(errPipe[0])

        if timedOut { kill(-pid, SIGKILL); kill(pid, SIGKILL) }
        var status: Int32 = 0
        while waitpid(pid, &status, 0) < 0 && errno == EINTR {}
        return CommandResult(status: WaitStatus.exitCode(status), stdout: out, stderr: err, timedOut: timedOut)
    }
}

/// A NULL-terminated array of C strings that frees itself.
final class CStringArray {
    let pointers: [UnsafeMutablePointer<CChar>?]
    init(_ strings: [String]) { pointers = strings.map { strdup($0) } + [nil] }
    deinit { for p in pointers { free(p) } }
}

/// The status word `waitpid` and the kernel's exit notification report for a process.
enum WaitStatus {
    /// The exit code (0 to 255) for a process that exited by itself, or the negated signal
    /// number for one a signal ended (-9 for SIGKILL).
    static func exitCode(_ status: Int32) -> Int32 {
        status & 0x7f == 0 ? (status >> 8) & 0xff : -(status & 0x7f)
    }
}
