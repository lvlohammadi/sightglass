import SwiftUI

/// Packages: a placeholder until its view is built. Shows only the standard empty state.
struct PackagesArea: View {
    var model: AppModel

    var body: some View {
        ContentUnavailableView("Packages", systemImage: "shippingbox", description: Text("Dependency folders, caches and toolchains appear here."))
            .frame(maxWidth: .infinity, minHeight: 420)
    }
}
