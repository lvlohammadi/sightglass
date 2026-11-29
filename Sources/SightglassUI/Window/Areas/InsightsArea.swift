import SwiftUI

/// Insights: a placeholder until its view is built. Shows only the standard empty state.
struct InsightsArea: View {
    var model: AppModel

    var body: some View {
        ContentUnavailableView("Insights", systemImage: "lightbulb", description: Text("Findings about this Mac appear here."))
            .frame(maxWidth: .infinity, minHeight: 420)
    }
}
