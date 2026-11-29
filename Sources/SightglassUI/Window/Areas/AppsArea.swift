import SwiftUI

/// Apps: a placeholder until its view is built. Shows only the standard empty state.
struct AppsArea: View {
    var model: AppModel

    var body: some View {
        ContentUnavailableView("Apps", systemImage: "square.grid.2x2", description: Text("Every app and what it used appears here."))
            .frame(maxWidth: .infinity, minHeight: 420)
    }
}
