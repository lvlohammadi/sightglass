import SightglassEngine
import SwiftUI

/// The SwiftUI root of one panel window. Reports its size so the window can fit it.
struct PanelRoot: View {
    var module: Module
    var model: AppModel
    var coordinator: PanelCoordinator
    var onSize: (CGSize) -> Void

    var body: some View {
        panel
            .fixedSize(horizontal: true, vertical: true)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { onSize($0) }
    }

    @ViewBuilder private var panel: some View {
        switch module {
        case .overview: OverviewPanel(model: model, coordinator: coordinator)
        case .cpu: CPUPanel(model: model, coordinator: coordinator)
        case .memory: MemoryPanel(model: model, coordinator: coordinator)
        case .network: NetworkPanel(model: model, coordinator: coordinator)
        case .disk: DiskPanel(model: model, coordinator: coordinator)
        case .power: PowerPanel(model: model, coordinator: coordinator)
        }
    }
}
