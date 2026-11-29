import SightglassEngine
import SwiftUI

/// The SwiftUI root of one panel window. Reports its size so the window can fit it.
struct PanelRoot: View {
    var module: Module
    var model: AppModel
    var coordinator: PanelCoordinator
    var onSize: (CGSize) -> Void

    var body: some View {
        let content = panel
            .fixedSize(horizontal: true, vertical: true)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { onSize($0) }
        // A change of look rebuilds the panel's content; tokens themselves are plain reads.
        let look = Look.observed
        Group {
            if let limit = coordinator.maxHeights[module] {
                // Taller than the screen: the header stays at the top and the rest scrolls.
                ScrollView(.vertical) { content }
                    .scrollIndicators(.automatic)
                    .frame(height: limit)
            } else {
                content
            }
        }
        .id(look)
        // If the window is ever taller than the content, the content sits at the top.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder private var panel: some View {
        switch module {
        case .overview: OverviewPanel(model: model, coordinator: coordinator)
        case .cpu: CPUPanel(model: model, coordinator: coordinator)
        case .memory: MemoryPanel(model: model, coordinator: coordinator)
        case .network: NetworkPanel(model: model, coordinator: coordinator)
        case .disk: DiskPanel(model: model, coordinator: coordinator)
        case .power: PowerPanel(model: model, coordinator: coordinator)
        case .developer: DeveloperPanel(model: model, coordinator: coordinator)
        case .ai: AIPanel(model: model, coordinator: coordinator)
        }
    }
}
