import Testing
@testable import SightglassUI

/// The Developer subtitle and the Overview note say "1 agent", never "1 agents".
@MainActor @Suite struct DeveloperCountWordingTests {
    @Test func singularForOne() {
        #expect(DeveloperPanelContent.agents(1) == "1 agent")
        #expect(DeveloperPanelContent.worktrees(1) == "1 worktree")
        #expect(DeveloperPanelContent.containers(1) == "1 container")
    }

    @Test func pluralOtherwise() {
        #expect(DeveloperPanelContent.agents(0) == "0 agents")
        #expect(DeveloperPanelContent.worktrees(4) == "4 worktrees")
        #expect(DeveloperPanelContent.containers(2) == "2 containers")
    }
}
