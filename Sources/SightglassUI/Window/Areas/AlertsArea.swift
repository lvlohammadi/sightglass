import SwiftUI

/// Alerts: a placeholder until its view is built. Shows only the standard empty state.
struct AlertsArea: View {
    var model: AppModel

    var body: some View {
        ContentUnavailableView("Alerts", systemImage: "bell", description: Text("Alert rules and their history appear here."))
            .frame(maxWidth: .infinity, minHeight: 420)
    }
}
