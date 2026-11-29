import SwiftUI

/// Network: a placeholder until its view is built. Shows only the standard empty state.
struct NetworkArea: View {
    var model: AppModel

    var body: some View {
        ContentUnavailableView("Network", systemImage: "network", description: Text("Apps, sites, connection quality and speed appear here."))
            .frame(maxWidth: .infinity, minHeight: 420)
    }
}
