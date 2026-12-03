import Foundation
import SightglassEngine
import Testing
@testable import SightglassDeveloper

/// The module's own commands: `worktrees`, `agents`, `containers`, `units`.
@Suite struct DeveloperCLITests {
    /// `~` stands for the home folder itself, never for a folder whose name only starts like it.
    @Test func homeIsShortenedOnAPathComponentBoundary() {
        let home = NSHomeDirectory()
        #expect(DeveloperCLI.shortenHome(home) == "~")
        #expect(DeveloperCLI.shortenHome(home + "/code/app") == "~/code/app")
        #expect(DeveloperCLI.shortenHome(home + "2/code/app") == home + "2/code/app")
        #expect(DeveloperCLI.shortenHome("/opt/x") == "/opt/x")
    }

    /// `--folder ~` and `--exclude ~` mean the home folder; an empty `--exclude` is refused.
    @Test func folderAndExcludeExpandTheHomeFolder() throws {
        let o = try DeveloperCLI.Options.parse(["worktrees", "--folder", "~", "--exclude", "~"])
        #expect(o.folders == [NSHomeDirectory()])
        #expect(o.excluded == [Paths.real(NSHomeDirectory())])
        #expect(throws: DeveloperCLI.Options.Problem.self) { try DeveloperCLI.Options.parse(["worktrees", "--exclude", ""]) }
        #expect(throws: DeveloperCLI.Options.Problem.self) { try DeveloperCLI.Options.parse(["worktrees", "--exclude"]) }
    }

    /// An option another command takes is refused, never accepted and ignored.
    @Test func optionsOfAnotherCommandAreRefused() throws {
        #expect(throws: DeveloperCLI.Options.Problem.self) { try DeveloperCLI.Options.parse(["agents", "--duration", "5"]) }
        #expect(throws: DeveloperCLI.Options.Problem.self) { try DeveloperCLI.Options.parse(["units", "--interval", "1"]) }
        #expect(throws: DeveloperCLI.Options.Problem.self) { try DeveloperCLI.Options.parse(["containers", "--size"]) }
        #expect(throws: DeveloperCLI.Options.Problem.self) { try DeveloperCLI.Options.parse(["--size", "agents"]) }
        #expect(throws: DeveloperCLI.Options.Problem.self) { try DeveloperCLI.Options.parse(["worktrees", "--interval", "1"]) }
        #expect(try DeveloperCLI.Options.parse(["worktrees", "--size", "--json"]).size)
        #expect(try DeveloperCLI.Options.parse(["agents", "--interval", "1", "--json"]).interval == 1)
        #expect(try DeveloperCLI.Options.parse(["containers", "--interval", "0.5"]).interval == 0.5)
        #expect(try DeveloperCLI.Options.parse(["units", "--duration", "5"]).duration == 5)
    }

    /// `units --json` reports the time it watched, which is longer than the duration asked for
    /// (the loop ends on the first sweep past it).
    @Test func theUnitsWatchIsMeasuredOnTheClock() {
        let clock = ManualClock()
        let start = clock.now()
        #expect(DeveloperCLI.watchedSeconds(since: start, clock: clock) == 0)
        clock.advance(seconds: 10.5)
        #expect(abs(DeveloperCLI.watchedSeconds(since: start, clock: clock) - 10.5) < 0.001)
    }
}
