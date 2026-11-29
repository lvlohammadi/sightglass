import SwiftUI

/// Timeline: a placeholder until its view is built. Shows only the standard empty state.
struct TimelineArea: View {
    var model: AppModel

    var body: some View {
        ContentUnavailableView("Timeline", systemImage: "chart.xyaxis.line", description: Text("Recorded history appears here."))
            .frame(maxWidth: .infinity, minHeight: 420)
    }
}
