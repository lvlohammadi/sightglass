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
}
