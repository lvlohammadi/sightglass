import Foundation
import Testing
@testable import SightglassDeveloper
@testable import SightglassEngine
@testable import SightglassInsights
@testable import SightglassPackages
@testable import SightglassCLI

@Suite struct ArgumentsTests {
    @Test func parsesCommandAndFlags() throws {
        let a = try Arguments.parse(["top", "--json", "--count", "5", "--by", "memory"])
        #expect(a.command == .top)
        #expect(a.json)
        #expect(a.count == 5)
        #expect(a.sort == .memory)
    }

    @Test func defaults() throws {
        let a = try Arguments.parse(["vitals"])
        #expect(a.command == .vitals)
        #expect(!a.json)
        #expect(a.interval == nil)
        #expect(a.count == 12)
        #expect(a.sort == .cpu)
        #expect(try Arguments.parse(["ports"]).command == .ports)
    }

    @Test func helpAndVersion() throws {
        #expect(try Arguments.parse([]).command == .help)
        #expect(try Arguments.parse(["--help"]).command == .help)
        #expect(try Arguments.parse(["top", "-h"]).command == .help)
        #expect(try Arguments.parse(["--version"]).command == .version)
    }

    @Test func rejectsWhatItDoesNotKnow() {
        #expect(throws: UsageError.self) { try Arguments.parse(["bogus"]) }
        #expect(throws: UsageError.self) { try Arguments.parse(["top", "--nope"]) }
        #expect(throws: UsageError.self) { try Arguments.parse(["top", "--count"]) }
        #expect(throws: UsageError.self) { try Arguments.parse(["top", "--count", "zero"]) }
        #expect(throws: UsageError.self) { try Arguments.parse(["top", "--count", "0"]) }
        #expect(throws: UsageError.self) { try Arguments.parse(["vitals", "--interval", "0.01"]) }
        #expect(throws: UsageError.self) { try Arguments.parse(["top", "--by", "luck"]) }
    }

    /// An option another command takes is refused, never accepted and ignored.
    @Test func optionsOfAnotherCommandAreRefused() throws {
        #expect(throws: UsageError.self) { try Arguments.parse(["vitals", "--count", "5"]) }
        #expect(throws: UsageError.self) { try Arguments.parse(["vitals", "--worktrees"]) }
        #expect(throws: UsageError.self) { try Arguments.parse(["--by", "memory", "vitals"]) }
        #expect(throws: UsageError.self) { try Arguments.parse(["ports", "--interval", "2"]) }
        #expect(throws: UsageError.self) { try Arguments.parse(["ports", "--sample"]) }
        #expect(throws: UsageError.self) { try Arguments.parse(["top", "--worktrees", "--processes"]) }
        #expect(try Arguments.parse(["ports", "--json"]).json)
        #expect(try Arguments.parse(["top", "--worktrees", "--sample", "--interval", "1"]).worktrees)
    }

    @Test func intervalIsBounded() throws {
        #expect(try Arguments.parse(["vitals", "--sample", "--interval", "2.5"]).interval == 2.5)
        #expect(throws: UsageError.self) { try Arguments.parse(["vitals", "--sample", "--interval", "600"]) }
    }

    /// Without --sample the running app's sample is read and an interval would be ignored: it is refused.
    @Test func intervalNeedsSample() throws {
        #expect(throws: UsageError.self) { try Arguments.parse(["vitals", "--interval", "5"]) }
        #expect(throws: UsageError.self) { try Arguments.parse(["top", "--interval", "5"]) }
        #expect(throws: UsageError.self) { try Arguments.parse(["top", "--worktrees", "--interval", "5"]) }
        #expect(try Arguments.parse(["top", "--interval", "5", "--sample"]).interval == 5)
        // `top --processes` always samples here, so its interval is always used.
        #expect(try Arguments.parse(["top", "--processes", "--interval", "5"]).interval == 5)
    }
}

@Suite struct TextTableTests {
    @Test func padsToTheWidestCellAndRightAlignsNumbers() {
        var table = TextTable(columns: [.init("OWNER"), .init("CPU", align: .right), .init("MEM", align: .right)])
        table.add(["Docker", "38.2%", "6.1 GB"])
        table.add(["Xcode", "4%", "12 MB"])
        let lines = table.render().split(separator: "\n").map(String.init)
        #expect(lines == [
            "OWNER     CPU     MEM",
            "Docker  38.2%  6.1 GB",
            "Xcode      4%   12 MB",
        ])
    }

    @Test func longCellsAreCutWithAnEllipsis() {
        var table = TextTable(columns: [.init("NAME", maxWidth: 8), .init("N", align: .right)])
        table.add(["A very long process name", "1"])
        #expect(table.render() == "NAME      N\nA very …  1")
    }

    /// A process may be named anything: a line break or an escape in a cell does not break the row.
    @Test func controlCharactersInACellBecomeSpaces() {
        var table = TextTable(columns: [.init("PROCESS"), .init("CPU", align: .right)])
        table.add(["a\nb", "1%"])
        table.add(["c\r\nd\te\u{1B}f", "22%"])
        #expect(table.render() == "PROCESS  CPU\na b       1%\nc d e f  22%")
        #expect(TextTable.oneLine("Xcode — beta é") == "Xcode — beta é")
    }

    @Test func noTrailingSpaces() {
        var table = TextTable(columns: [.init("A"), .init("B")])
        table.add(["long value", "x"])
        table.add(["s", ""])
        #expect(table.render().split(separator: "\n").allSatisfy { !$0.hasSuffix(" ") })
    }
}

@Suite struct ReadingTextTests {
    @Test func threeStates() {
        #expect(Text.percent(.measured(0.234)) == "23%")
        #expect(Text.percent(.estimated(0.234)) == "≈23%")
        #expect(Text.percent(.unavailable("x")) == "—")
        #expect(Text.percent(.measured(0.0234), decimals: 1) == "2.3%")
        #expect(Text.bytes(.measured(6_549_825_126)) == "6.1 GB")
        #expect(Text.bytes(.unavailable("x")) == "—")
        #expect(Text.rate(.measured(4_204_019)) == "4.2 MB/s")
        #expect(Text.rate(.estimated(4_204_019)) == "≈4.2 MB/s")
        #expect(Text.watts(.measured(14.23)) == "14.2 W")
        #expect(Text.watts(.measured(0.0213)) == "21 mW")
        #expect(Text.watts(.measured(0)) == "0 mW")
        #expect(Text.watts(.unavailable("x")) == "—")
    }
}

@Suite struct ProcessesFlagTests {
    @Test func parsesProcessesFlag() throws {
        let a = try Arguments.parse(["top", "--processes", "--json", "--interval", "5"])
        #expect(a.processes)
        #expect(a.interval == 5)
    }

    /// `top --processes --by memory` sorts by memory, as `top --by memory` does.
    @Test func processRowsFollowTheSortKey() {
        let rows = [
            Commands.ProcessRow(pid: 1, name: "a", owner: "A", ownerKind: "app", cpu: 0.9, footprintBytes: 10, energyWatts: 0.2),
            Commands.ProcessRow(pid: 2, name: "b", owner: "B", ownerKind: "app", cpu: 0.1, footprintBytes: 30, energyWatts: 0.1),
            Commands.ProcessRow(pid: 3, name: "c", owner: "C", ownerKind: "app", cpu: 0.5, footprintBytes: 20, energyWatts: 0.3),
        ]
        #expect(Commands.sorted(rows, by: .cpu).map(\.pid) == [1, 3, 2])
        #expect(Commands.sorted(rows, by: .memory).map(\.pid) == [2, 3, 1])
        #expect(Commands.sorted(rows, by: .energy).map(\.pid) == [3, 1, 2])
    }
}

/// The help is one table: every command the tool routes is listed, and the summaries line up.
@Suite struct HelpTableTests {
    @Test func everyCommandIsListed() {
        let listed = Set(Arguments.commandTable.map(\.name))
        let routed = DeveloperCLI.commands.union(PackagesCLI.commands).union(InsightsCLI.commands).union(HistoryCLI.commands)
            .union(["vitals", "top", "ports", "net", "ai", "serve", "capture"])
        #expect(listed == routed)
        for name in routed { #expect(Arguments.usage.contains("\n  \(name) ")) }
    }

    @Test func columnsLineUp() {
        let lines = Arguments.usage.split(separator: "\n").map(String.init)
        let commands = lines.filter { line in Arguments.commandTable.contains { line.hasPrefix("  \($0.name) ") } }
        #expect(commands.count == Arguments.commandTable.count)
        let starts = Set(commands.map { line -> Int in
            let afterName = line.dropFirst(2).drop { $0 != " " }
            return line.count - afterName.drop { $0 == " " }.count
        })
        #expect(starts.count == 1)
    }
}

@Suite struct InsightsDiskHoldingsTests {
    @Test func folderOptionIsRepeatable() throws {
        let o = try InsightsCLI.Options.parse(["insights", "--folder", "/tmp", "--folder", "~"])
        #expect(o.folders == ["/tmp", NSHomeDirectory()])
        #expect(try InsightsCLI.Options.parse(["insights"]).folders.isEmpty)
    }

    @Test func onlyMeasuredSizesBecomeHoldings() {
        let at = Date(timeIntervalSince1970: 1_800_000_000)
        let measured = Worktree(path: "/code/a", repository: "a", repositoryRoot: "/code/a", isMain: true, branch: "main", isDetached: false,
                                isLocked: false, isPrunable: false, changedFiles: .measured(0), ahead: .measured(0), behind: .measured(0),
                                lastCommit: .measured(at), isDefaultBranch: true, merged: .unavailable("default"), mergedInto: [],
                                size: .measured(4_000_000_000), sizeMeasuredAt: at, activity: WorktreeActivity(processes: [], ports: [], containers: []))
        var unknown = measured
        unknown.path = "/code/b"; unknown.size = .unavailable("Not measured"); unknown.sizeMeasuredAt = nil
        let holdings = InsightsDiskHoldings.holdings(worktrees: [measured, unknown], folders: [], measuredAt: at)
        #expect(holdings.map(\.entity.key) == ["worktree:/code/a"])
        #expect(holdings.first?.bytes == 4e9 && holdings.first?.lastActivity == at)
    }
}


@Suite struct CLIFaultTests {
    /// A bad invocation prints one line and where the help is, not the whole usage text.
    @Test func usageErrorsAreOneLineAndPointToHelp() {
        #expect(CLIUsage.error("Unknown option --bogus", command: "top") == "sightglass top: Unknown option --bogus\nSee `sightglass top --help`.\n")
        #expect(CLIUsage.error("Unknown command \"x\"", command: nil).hasPrefix("sightglass: "))
    }

    /// `top` has one schema whatever the source: owners, other, remainder and busy cores.
    @Test func topJSONHasOneSchemaWithItsSource() throws {
        let out = Commands.TopOutput(source: "app-live", windowSeconds: 2, owners: [], worktrees: nil, other: nil, remainder: nil,
                                     totalProcessCount: 1, unreadableProcessCount: 0, attributedCPUFraction: .measured(1),
                                     busyCores: .measured(0.5), windowStart: nil, windowEnd: nil, coreCount: 11)
        let text = try Commands.jsonText(out, source: "app-live")
        for key in ["\"source\"", "\"owners\"", "\"busyCores\"", "\"coreCount\"", "\"cpuConvention\""] { #expect(text.contains(key)) }
    }

    /// A worktree that is not a folder is an error, never a receipt of zero.
    @Test func receiptForAMissingFolderFails() async {
        let db = FileManager.default.temporaryDirectory.appendingPathComponent("receipt-\(UUID().uuidString).sqlite").path
        #expect(await HistoryCLI.run(["receipt", "--worktree", "/nonexistent-\(UUID().uuidString)", "--db", db]) != 0)
    }
}

/// Values that cannot be right fail with one line and exit 64, never a silent default.
@Suite struct BadValueTests {
    @Test func missingFoldersAreRejectedEverywhere() throws {
        #expect(CLIUsage.folderProblem("--folder", "/nonexistent-\(UUID().uuidString)")?.contains("no folder") == true)
        #expect(CLIUsage.folderProblem("--folder", "/etc/hosts")?.contains("is a file") == true)
        #expect(CLIUsage.folderProblem("--folder", "~") == nil)
        #expect(throws: (any Error).self) { try DeveloperCLI.Options.parse(["worktrees", "--folder", "/nonexistent"]) }
        #expect(throws: (any Error).self) { try InsightsCLI.Options.parse(["insights", "--folder", "/nonexistent"]) }
        #expect(throws: (any Error).self) { try PackagesCLI.parse(["deps", "--root", "/nonexistent"]) }
    }

    @Test func rulesFileProblemsAreOneLine() {
        let corrupted = DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "x"))
        #expect(InsightsCLI.jsonProblem(corrupted) == "not valid JSON")
    }
}

@Suite struct SmallFaultTests {
    @Test func freeSpaceIsSaidOneWay() {
        var v = VolumeSpace(name: "Macintosh HD", mountPoint: "/", totalBytes: 494_000_000_000, availableBytes: 34_900_000_000,
                            purgeableBytes: .measured(6_900_000_000), isBoot: true)
        #expect(Format.volumeFree(v) == "free 28 GB · ≈ 6.9 GB more can be purged" || Format.volumeFree(v) == "free 28.0 GB · ≈ 6.9 GB more can be purged")
        #expect(v.freeNowBytes == 28_000_000_000)
        v.purgeableBytes = .unavailable("x")
        #expect(Format.volumeFree(v).hasPrefix("free 34.9 GB") && !Format.volumeFree(v).contains("purged"))
    }

    @Test func rootIsNotAWorktreeAndTinyEnergyIsNotZero() {
        #expect(DeveloperCLI.worktreeCell("/") == "—" && DeveloperCLI.worktreeCell(nil) == "—")
        #expect(DeveloperCLI.worktreeCell(NSHomeDirectory() + "/code/app") == "~/code/app")
        #expect(Format.power(0.0002).text == "<1 mW")
    }

    /// `~` stands for the home folder itself, never for a folder whose name only starts like it.
    @Test func homeIsShortenedOnAPathComponentBoundary() {
        let home = NSHomeDirectory()
        #expect(TopText.shortenHome(home) == "~")
        #expect(TopText.shortenHome(home + "/code/app") == "~/code/app")
        #expect(TopText.shortenHome(home + "2/code/app") == home + "2/code/app")
    }
}

@Suite struct CaptureCommandTests {
    @Test func captureNeedsOneFileAndASaneInterval() throws {
        #expect(try CaptureCLI.parse(["out.json"]) == .init(file: "out.json", interval: 2))
        #expect(try CaptureCLI.parse(["out.json", "--interval", "5"])?.interval == 5)
        #expect(throws: UsageError.self) { try CaptureCLI.parse([]) }
        #expect(throws: UsageError.self) { try CaptureCLI.parse(["a.json", "b.json"]) }
        #expect(throws: UsageError.self) { try CaptureCLI.parse(["a.json", "--interval", "0.1"]) }
        #expect(try CaptureCLI.parse(["--help"]) == nil)
    }

    /// A file that cannot be written is refused before sampling, with exit 64.
    @Test func captureRefusesAFileItCannotWrite() async {
        let missing = "/nonexistent-\(UUID().uuidString)/x.json"
        #expect(CaptureCLI.fileProblem(missing)?.contains("no folder") == true)
        #expect(CaptureCLI.fileProblem(NSTemporaryDirectory())?.contains("is a folder") == true)
        #expect(CaptureCLI.fileProblem(NSTemporaryDirectory() + "capture-\(UUID().uuidString).json") == nil)
        #expect(CaptureCLI.fileProblem("out.json") == nil)
        #expect(await CaptureCLI.run([missing]) == 64)
    }
}
