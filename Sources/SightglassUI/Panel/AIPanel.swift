import SwiftUI

/// AI: a placeholder until its view is built. Shows only the standard empty state.
struct AIPanel: View {
    var model: AppModel

    var body: some View {
        ContentUnavailableView("AI", systemImage: "sparkles", description: Text("Local model servers and coding tools appear here."))
            .frame(width: 360, height: 240)
    }
}
