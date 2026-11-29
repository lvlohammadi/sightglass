import SwiftUI

/// The composable panel for `--render` (DESIGN.md 16.7): the default layout, a custom one with
/// several graphs and two module cards, and edit mode.
final class PanelLayoutGallery: GalleryEntries {
    override class var entries: [GalleryEntry] {
        [
            GalleryEntry("panel-layout-default") { context in
                OverviewPanel(model: context.model, coordinator: context.coordinator, layoutOverride: .standard)
            },
            GalleryEntry("panel-layout-custom") { context in
                OverviewPanel(model: context.model, coordinator: context.coordinator, layoutOverride: PanelLayoutGallery.custom)
            },
            GalleryEntry("panel-layout-edit") { context in
                OverviewPanel(model: context.model, coordinator: context.coordinator, startEditing: true,
                              layoutOverride: PanelLayoutGallery.custom)
            },
            GalleryEntry("settings-panel-layout") { context in
                VStack(alignment: .leading, spacing: 14) {
                    PanelLayoutSettings(styles: context.model.settings.appearance)
                    Hairline()
                    ModuleSectionsSettings(styles: context.model.settings.appearance)
                }
                .padding(16)
                .frame(width: 640)
            },
        ]
    }

    static var custom: PanelLayout {
        PanelLayout(blocks: [
            PanelBlock(.module(.disk), size: .compact),
            PanelBlock(.module(.power), size: .compact),
            PanelBlock(.graph(GraphBlock(series: .cpu, style: .bars)), size: .regular),
            PanelBlock(.graph(GraphBlock(series: .download, style: .line)), size: .compact),
            PanelBlock(.graph(GraphBlock(series: .temperature, style: .step)), size: .compact),
            PanelBlock(.owners(OwnersBlock(measure: .memory, rows: 4))),
            PanelBlock(.facts(.cpu)),
            PanelBlock(.selfCost),
        ])
    }
}
