import Foundation
import SightglassEngine

/// `sightglass capture <file>`: a fixture of this Mac for the replay tests (PRD 9), so owners of
/// other chips can contribute one. Names, paths and folders are anonymized before writing.
public enum CaptureCLI {
    public static let command = "capture"

    static let usage = """
        Usage: sightglass capture <file.json> [--interval <s>]

        Reads the CPU, memory, network and process sources twice, <s> seconds apart (default 2),
        and writes the raw readings and the engine's result to <file.json>. Every process name,
        path and folder is replaced by a token and arguments are dropped, so the file can be shared.
        Add it under Tests/SightglassEngineTests/Fixtures/ to have the tests replay it.
        """

    struct Options: Equatable {
        var file: String
        var interval: Double = 2
    }

    static func parse(_ argv: [String]) throws -> Options? {
        if argv.contains("-h") || argv.contains("--help") { return nil }
        var file: String?, interval = 2.0, i = 0
        while i < argv.count {
            switch argv[i] {
            case "--interval":
                i += 1
                guard i < argv.count, let s = Double(argv[i]), s >= 0.5, s <= 60 else { throw UsageError("--interval must be between 0.5 and 60 seconds") }
                interval = s
            case let a where a.hasPrefix("-"): throw UsageError("Unknown option \(a)")
            case let a:
                guard file == nil else { throw UsageError("Only one file, got \"\(a)\" too") }
                file = a
            }
            i += 1
        }
        guard let file else { throw UsageError("capture needs a file to write") }
        return Options(file: file, interval: interval)
    }

    /// The one-line problem when `file` cannot be written: its folder does not exist, or it names a
    /// folder. Nil when it can. Checked before sampling, so a bad path does not cost the wait.
    static func fileProblem(_ file: String) -> String? {
        let url = URL(fileURLWithPath: (file as NSString).expandingTildeInPath)
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue {
            return "\(file) is a folder, not a file to write"
        }
        return CLIUsage.folderProblem(file, url.deletingLastPathComponent().path)
    }

    public static func run(_ argv: [String]) async -> Int32 {
        let options: Options
        do {
            guard let parsed = try parse(argv) else { print(usage); return 0 }
            if let problem = fileProblem(parsed.file) { throw UsageError(problem) }
            options = parsed
        } catch {
            FileHandle.standardError.write(Data(CLIUsage.error("\(error)", command: command).utf8))
            return 64
        }
        do {
            let fixture = try await FixtureCapture.capture(interval: options.interval)
            let data = try FixtureCodec.encode(fixture)
            let url = URL(fileURLWithPath: (options.file as NSString).expandingTildeInPath)
            try data.write(to: url, options: .atomic)
            print("Wrote \(TopText.shortenHome(url.path)): \(fixture.machine.chip), "
                  + "\(fixture.reads.last?.processes.processes.count ?? 0) processes (anonymized), "
                  + String(format: "%.2f s between reads.", fixture.elapsedSeconds))
            return 0
        } catch {
            FileHandle.standardError.write(Data("sightglass capture: \(error)\n".utf8))
            return 1
        }
    }
}
