import Darwin
import Foundation
import Synchronization
import Testing
@testable import SightglassPackages

/// A temporary folder tree for one test, under the system temporary folder (never the home folder).
/// Removed when the test ends.
final class Fixture: @unchecked Sendable {
    let root: String

    init() {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("sightglass-packages-\(UUID().uuidString)").path
        try? FileManager.default.createDirectory(atPath: base, withIntermediateDirectories: true)
        root = ScanRoots.canonical(base) ?? base
    }

    deinit {
        // Restore permissions first so locked test folders can be removed.
        chmod(root, 0o755)
        restoreLocked(root)
        try? FileManager.default.removeItem(atPath: root)
    }

    private func restoreLocked(_ path: String) {
        for name in (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? [] {
            let child = path + "/" + name
            var st = stat()
            guard lstat(child, &st) == 0, st.st_mode & S_IFMT == S_IFDIR else { continue }
            chmod(child, 0o755)
            restoreLocked(child)
        }
    }

    func path(_ relative: String) -> String { relative.isEmpty ? root : root + "/" + relative }

    @discardableResult
    func dir(_ relative: String) -> String {
        let p = path(relative)
        try? FileManager.default.createDirectory(atPath: p, withIntermediateDirectories: true)
        return p
    }

    /// Writes `bytes` random bytes (random, so APFS cannot compress or deduplicate them).
    @discardableResult
    func file(_ relative: String, bytes: Int = 0, text: String? = nil, executable: Bool = false) -> String {
        let p = path(relative)
        dir((relative as NSString).deletingLastPathComponent)
        let data: Data
        if let text {
            data = Data(text.utf8)
        } else {
            var random = [UInt8](repeating: 0, count: bytes)
            if bytes > 0 { arc4random_buf(&random, bytes) }
            data = Data(random)
        }
        FileManager.default.createFile(atPath: p, contents: data)
        Self.settle(p)
        if executable { chmod(p, 0o755) }
        return p
    }

    /// APFS allocates a new file's blocks lazily, so its block count can change between two
    /// measurements made a moment apart (the test's own and du's). Flushing it to disk fixes
    /// the allocation before anything measures it.
    static func settle(_ path: String) {
        let fd = open(path, O_RDONLY)
        guard fd >= 0 else { return }
        fsync(fd)
        close(fd)
    }

    func hardLink(_ existing: String, _ new: String) {
        dir((new as NSString).deletingLastPathComponent)
        link(path(existing), path(new))
    }

    func symlink(_ target: String, _ relative: String) {
        dir((relative as NSString).deletingLastPathComponent)
        Darwin.symlink(target, path(relative))
    }

    /// A file of `size` bytes with one byte written at the end: almost all of it is a hole.
    func sparse(_ relative: String, size: Int) {
        let p = path(relative)
        let fd = open(p, O_CREAT | O_WRONLY, 0o644)
        guard fd >= 0 else { return }
        lseek(fd, off_t(size - 1), SEEK_SET)
        var byte: UInt8 = 1
        write(fd, &byte, 1)
        fsync(fd)   // settle the allocation before it is measured (see `settle`)
        close(fd)
    }

    /// An APFS clone of `existing` (copy-on-write: shares every block until one copy changes).
    func clone(_ existing: String, _ new: String) {
        dir((new as NSString).deletingLastPathComponent)
        clonefile(path(existing), path(new), 0)
    }

    func setModified(_ relative: String, secondsAgo: TimeInterval) {
        let date = Date().addingTimeInterval(-secondsAgo)
        try? FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: path(relative))
    }

    func remove(_ relative: String) { try? FileManager.default.removeItem(atPath: path(relative)) }
}

/// Runs `/usr/bin/du -sk` (or `-skc` for several paths) on fixture folders and returns the last number printed.
func du(_ paths: [String]) -> UInt64? {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/du")
    process.arguments = (paths.count > 1 ? ["-skc"] : ["-sk"]) + paths
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice
    guard (try? process.run()) != nil else { return nil }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    let lines = String(decoding: data, as: UTF8.self).split(separator: "\n")
    return lines.last.flatMap { $0.split(separator: "\t").first }.flatMap { UInt64($0) }
}

/// Checks that a measurement equals `du` without racing the file system.
///
/// APFS can still be settling a new file's allocation when the test measures it, so a reading and
/// `du` taken a moment apart may legitimately differ. This measures, runs `du`, and measures again,
/// and compares only an attempt where the two measurements around `du` agree, which means the tree
/// held still while `du` ran. If it never holds still in ten tries, that is reported as a failure too.
func expectMatchesDu(_ paths: [String], sourceLocation: SourceLocation = #_sourceLocation,
                     _ measure: () -> UInt64) {
    for attempt in 0..<10 {
        let before = measure()
        let reference = du(paths)
        let after = measure()
        if before == after {
            #expect(after == reference, "measured \(after) KiB, du says \(reference.map(String.init) ?? "nothing")",
                    sourceLocation: sourceLocation)
            return
        }
        if attempt < 9 { usleep(100_000) }
    }
    Issue.record("The tree kept changing; no stable reading to compare with du", sourceLocation: sourceLocation)
}

/// `DiskUsage.measure` of one folder against `du -sk`, race-free.
func expectMatchesDu(_ path: String, sourceLocation: SourceLocation = #_sourceLocation) {
    expectMatchesDu([path], sourceLocation: sourceLocation) { duKilobytes(blocks: DiskUsage.measure(path).allocatedBlocks) }
}

/// Several folders counted together against one `du -skc`, race-free.
func expectCombinedMatchesDu(_ paths: [String], sourceLocation: SourceLocation = #_sourceLocation) {
    expectMatchesDu(paths, sourceLocation: sourceLocation) { CombinedUsage(paths.map { DiskUsage.measure($0) }).kilobytes }
}

/// Records every command instead of running it, and answers from a table.
final class FakeRunner: CommandRunning, @unchecked Sendable {
    private let lock = Mutex<[(String, [String])]>([])
    var answers: [String: CommandResult]

    init(_ answers: [String: CommandResult] = [:]) {
        self.answers = answers
    }

    var calls: [(String, [String])] { lock.withLock { $0 } }

    func run(_ executable: String, _ arguments: [String], searchPath: [String], timeout: Double) -> CommandResult {
        lock.withLock { $0.append((executable, arguments)) }
        let key = ((executable as NSString).lastPathComponent + " " + arguments.joined(separator: " "))
        return answers[key] ?? CommandResult(status: 1, output: "")
    }
}

struct FakeProcesses: ProcessListing {
    var entries: [ProcessEntry] = []
    func processes() -> [ProcessEntry] { entries }
}

struct FakeUsage: FolderUseProbing {
    var result: [FolderUse] = []
    func uses(folder: String, project: String) -> [FolderUse] { result }
}

final class FakeRemover: FolderRemoving, @unchecked Sendable {
    private let lock = Mutex<[String]>([])
    var trashed: [String] { lock.withLock { $0 } }
    func moveToTrash(_ path: String) throws -> String? {
        lock.withLock { $0.append(path) }
        return "/fake/Trash/" + (path as NSString).lastPathComponent
    }
    func delete(_ path: String) throws -> Int { try SafeFolderRemover().delete(path) }
}

extension Fixture {
    /// An environment whose home and system folders live in this fixture.
    func environment(variables: [String: String] = [:], runner: FakeRunner = FakeRunner(),
                     processes: [ProcessEntry] = []) -> MachineEnvironment {
        dir("home")
        dir("sys")
        var vars = variables
        if vars["PATH"] == nil { vars["PATH"] = path("home/bin") }
        return MachineEnvironment(home: path("home"), variables: vars, systemRoot: path("sys"), commands: runner,
                                  processList: FakeProcesses(entries: processes), userCacheDirectory: path("usercache"))
    }
}
