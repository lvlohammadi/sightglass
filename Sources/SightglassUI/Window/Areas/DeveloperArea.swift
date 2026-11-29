import SwiftUI

/// Developer: a placeholder until its view is built. Shows only the standard empty state.
struct DeveloperArea: View {
    var model: AppModel

    var body: some View {
        ContentUnavailableView("Developer", systemImage: "chevron.left.forwardslash.chevron.right", description: Text("Worktrees, agents, containers and builds appear here."))
            .frame(maxWidth: .infinity, minHeight: 420)
    }
}
