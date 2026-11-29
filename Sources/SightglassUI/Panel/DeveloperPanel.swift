import SwiftUI

/// Developer: a placeholder until its view is built. Shows only the standard empty state.
struct DeveloperPanel: View {
    var model: AppModel

    var body: some View {
        ContentUnavailableView("Developer", systemImage: "chevron.left.forwardslash.chevron.right", description: Text("Worktrees, agents, containers and builds appear here."))
            .frame(width: 360, height: 240)
    }
}
