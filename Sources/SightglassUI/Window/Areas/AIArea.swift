import SwiftUI

/// AI: a placeholder until its view is built. Shows only the standard empty state.
struct AIArea: View {
    var model: AppModel

    var body: some View {
        ContentUnavailableView("AI", systemImage: "sparkles", description: Text("Local model servers, coding-tool usage and provider status appear here."))
            .frame(maxWidth: .infinity, minHeight: 420)
    }
}
