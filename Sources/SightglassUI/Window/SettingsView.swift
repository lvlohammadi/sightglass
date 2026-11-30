import AppKit
import SightglassEngine
import SwiftUI

/// The menu bar section of Settings: the items with a live preview drawn by the real renderer,
/// how each item draws, and the refresh. Labels, not prose; explanations are in tooltips.
/// It takes the width it is given: rows put their control under the label before they clip.
struct MenuBarSettings: View {
    @Bindable var settings: AppSettings
    /// Items whose style editor starts open (the screenshot tool opens some).
    var expanded: Set<Module> = []

    var body: some View {
        let styles = settings.appearance
        VStack(alignment: .leading, spacing: 18) {
            SettingsGroup(title: String(localized: "Items")) {
                MenuBarPreview(settings: settings)
                    .padding(10)
                Hairline()
                ForEach(Array(settings.items.enumerated()), id: \.element.id) { index, item in
                    if index > 0 { Hairline() }
                    ItemRow(settings: settings, styles: styles, item: item, index: index, expanded: expanded.contains(item.module))
                        .padding(.horizontal, 12).padding(.vertical, 7)
                }
                Hairline()
                AdaptiveRow(String(localized: "Glyph only")) {
                    Toggle("Glyph only", isOn: $settings.glyphOnly)
                        .toggleStyle(.switch).controlSize(.small).labelsHidden()
                }
                .help("The combined item shows only the Sightglass glyph, for a crowded menu bar.")
            }
            SettingsGroup(title: String(localized: "Layout")) {
                MenuBarLayoutRows(styles: styles)
                Hairline()
                AdaptiveRow(String(localized: "Refresh")) {
                    Picker("Menu bar refresh", selection: $settings.menuBarRefresh) {
                        Text("1 s").tag(1.0)
                        Text("2 s").tag(2.0)
                        Text("5 s").tag(5.0)
                    }
                    .settingsPicker().labelsHidden().fixedSize()
                }
                .help("macOS 27 spends about 1% of one core redrawing a menu bar item once a second. Panels always update every second; recording is not affected.")
                Hairline()
                HStack {
                    Spacer()
                    Button("Reset styles") { styles.resetMenuBar() }.controlSize(.small)
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
            }
            SettingsGroup(title: String(localized: "Panel")) {
                PanelLayoutSettings(styles: styles)
                    .padding(12)
            }
            SettingsGroup(title: String(localized: "Module panels")) {
                ModuleSectionsSettings(styles: styles)
                    .padding(12)
            }
        }
    }
}

/// The combined panel's layout: the editor beside a live preview drawn by the panel's own views.
struct PanelLayoutSettings: View {
    var styles: StyleSettings

    var body: some View {
        let layout = Binding(get: { styles.panelLayout }, set: { styles.panelLayout = $0 })
        ViewThatFits(in: .horizontal) {
            // The editor takes the width the preview leaves, so block names are not cut.
            HStack(alignment: .top, spacing: 14) {
                editor(layout).frame(minWidth: 320, maxWidth: .infinity, alignment: .leading)
                PanelLayoutPreview(layout: styles.panelLayout).fixedSize()
            }
            VStack(alignment: .leading, spacing: 14) {
                editor(layout)
                PanelLayoutPreview(layout: styles.panelLayout)
            }
        }
    }

    private func editor(_ layout: Binding<PanelLayout>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            PanelLayoutEditor(layout: layout)
            Button("Reset to default") { styles.panelLayout = .standard }
                .controlSize(.small)
        }
    }
}

/// The panel at three quarters of its size, from the running app's model.
struct PanelLayoutPreview: View {
    var layout: PanelLayout
    static let scale: CGFloat = 0.72
    /// The panel's own height, so the scaled preview takes only its scaled height.
    @State private var height: CGFloat = 400

    var body: some View {
        if let model = PanelPreviewSource.shared.model, let coordinator = PanelPreviewSource.shared.coordinator {
            VStack(alignment: .leading, spacing: Look.current.sectionGap) {
                PanelLayoutContent(layout: layout, model: model, coordinator: coordinator)
            }
            .padding(Look.current.panelPadding)
            .frame(width: 400, alignment: .topLeading)
            .allowsHitTesting(false)
            .card(radius: Tokens.Radius.panel)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            .scaleEffect(Self.scale, anchor: .topLeading)
            .frame(width: 400 * Self.scale, height: height * Self.scale, alignment: .topLeading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Panel preview")
        } else {
            QuietNote(text: String(localized: "The preview shows the running app's figures"))
                .frame(width: 400 * Self.scale)
        }
    }
}

/// Each module panel's optional sections: shown or hidden, and their order.
struct ModuleSectionsSettings: View {
    var styles: StyleSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach([Module.cpu, .memory, .disk, .power, .network, .developer, .ai], id: \.self) { module in
                let sections = styles.sections(module)
                VStack(alignment: .leading, spacing: 4) {
                    Text(module.title).capStyle()
                    ForEach(Array(sections.entries.enumerated()), id: \.element.section) { index, entry in
                        HStack(spacing: 8) {
                            Toggle(entry.section.title, isOn: Binding(get: { entry.shown }, set: { shown in
                                var s = styles.sections(module); s.setShown(entry.section, shown); styles.sections[module] = s
                            }))
                            .toggleStyle(.visibleCheckbox)
                            Spacer()
                            Button { var s = styles.sections(module); s.move(entry.section, by: -1); styles.sections[module] = s } label: {
                                Image(systemName: "chevron.up")
                            }
                            .disabled(index == 0)
                            .accessibilityLabel(String(localized: "Move \(entry.section.title) up"))
                            Button { var s = styles.sections(module); s.move(entry.section, by: 1); styles.sections[module] = s } label: {
                                Image(systemName: "chevron.down")
                            }
                            .disabled(index == sections.entries.count - 1)
                            .accessibilityLabel(String(localized: "Move \(entry.section.title) down"))
                        }
                        .buttonStyle(.plain).controlSize(.small).font(Tokens.Typography.small)
                    }
                }
            }
            Button("Reset panels to default") { styles.resetPanelLayout() }
                .controlSize(.small)
        }
    }
}

/// The appearance section: the app's look (DESIGN.md 16).
struct AppearanceSettings: View {
    @Bindable var settings: AppSettings

    var body: some View {
        SettingsGroup(title: String(localized: "Look")) {
            LookRow(title: String(localized: "Theme"), selection: lookBinding(\.theme), options: Look.Theme.allCases, label: \.title)
                .help(Look.reduceTransparency
                      ? "Reduce Transparency is on in System Settings, so panels use the opaque surface."
                      : "Glass panels, or the opaque surface. Reduce Transparency always uses the surface.")
            Hairline()
            LookRow(title: String(localized: "Palette"), selection: lookBinding(\.palette), options: Look.PaletteStyle.allCases, label: \.title)
                .help("Spectrum: one hue per resource. Mono: one blue, resources differ in lightness. Accent: the same from your accent colour.")
            Hairline()
            LookRow(title: String(localized: "Graphs"), selection: lookBinding(\.graph), options: Look.GraphStyle.allCases, label: \.title)
            Hairline()
            LookRow(title: String(localized: "Density"), selection: lookBinding(\.density), options: Look.Density.allCases, label: \.title)
            Hairline()
            LookRow(title: String(localized: "Figures"), selection: lookBinding(\.figures), options: Look.Figures.allCases, label: \.title)
                .help("The digits of every value. All three keep fixed widths.")
        }
    }

    private func lookBinding<V>(_ key: WritableKeyPath<Look, V>) -> Binding<V> {
        let styles = settings.appearance
        return Binding(get: { styles.look[keyPath: key] }, set: { styles.look[keyPath: key] = $0 })
    }
}

/// A label and its control on one line when they fit, the control under the label when not:
/// a row never clips its label or its control.
struct AdaptiveRow<Content: View>: View {
    var title: String
    @ViewBuilder var content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    /// One rule for every row: the label and its control share a line. When the control does not
    /// fit beside the label, segmented controls become a pop-up menu (`settingsPicker()`), still
    /// on the same line; only a row that does not fit even then puts its control under the label.
    var body: some View {
        ViewThatFits(in: .horizontal) {
            line(compact: false)
            line(compact: true)
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                HStack(spacing: 8) { content }.environment(\.compactSettingsControls, true)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension AdaptiveRow {
    private func line(compact: Bool) -> some View {
        HStack(spacing: 8) {
            Text(title).lineLimit(1).fixedSize()
            Spacer(minLength: 12)
            HStack(spacing: 8) { content }.fixedSize().environment(\.compactSettingsControls, compact)
        }
    }
}

extension EnvironmentValues {
    /// Set by `AdaptiveRow` when its control must be narrow to stay beside its label.
    @Entry var compactSettingsControls = false
}

/// A settings picker: segmented where there is room, a pop-up menu where there is not.
private struct SettingsPickerStyle: ViewModifier {
    @Environment(\.compactSettingsControls) private var compact
    func body(content: Content) -> some View {
        if compact { content.pickerStyle(.menu).fixedSize() } else { content.pickerStyle(.segmented) }
    }
}

extension View {
    /// Use instead of `.settingsPicker()` inside an `AdaptiveRow`.
    func settingsPicker() -> some View { modifier(SettingsPickerStyle()) }
}

/// Grouping, spacing, width and labels of the menu bar items (DESIGN.md 16.5).
private struct MenuBarLayoutRows: View {
    var styles: StyleSettings

    private func binding<V>(_ key: WritableKeyPath<MenuBarLayout, V>) -> Binding<V> {
        Binding(get: { styles.layout[keyPath: key] }, set: { styles.layout[keyPath: key] = $0 })
    }

    var body: some View {
        let layout = styles.layout
        VStack(spacing: 0) {
            row(String(localized: "Group")) {
                Toggle("Group", isOn: binding(\.grouped)).labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
            .help("One item for every module, with our spacing; each cell still opens its own panel. Off: one item per module, with the wider gap macOS puts between items.")
            Hairline()
            row(String(localized: "Gap")) {
                Picker("Gap", selection: Binding(get: { MenuBarLayout.gapPresets.first { $0.value == layout.gap }?.value ?? -1 },
                                                 set: { if $0 >= 0 { styles.layout.gap = $0 } })) {
                    ForEach(MenuBarLayout.gapPresets, id: \.value) { Text($0.title).tag($0.value) }
                    if !MenuBarLayout.gapPresets.contains(where: { $0.value == layout.gap }) { Text("Custom").tag(CGFloat(-1)) }
                }
                .settingsPicker().labelsHidden().fixedSize()
                Slider(value: binding(\.gap), in: MenuBarLayout.gapRange, step: 1).frame(width: 90).controlSize(.small)
                    .accessibilityValue("\(Int(layout.gap)) points")
                points(layout.gap)
            }
            .help("Space between cells.")
            Hairline()
            row(String(localized: "Padding")) {
                Slider(value: binding(\.padding), in: MenuBarLayout.paddingRange, step: 1).frame(width: 90).controlSize(.small)
                    .accessibilityValue("\(Int(layout.padding)) points")
                points(layout.padding)
            }
            .help("Space on each side of a cell's content.")
            Hairline()
            row(String(localized: "Width")) {
                Picker("Width", selection: binding(\.width)) {
                    ForEach(MenuBarLayout.WidthMode.allCases, id: \.self) { Text($0.title).tag($0).help($0.help) }
                }
                .settingsPicker().labelsHidden().fixedSize()
            }
            .help(layout.width.help)
            Hairline()
            row(String(localized: "Labels")) {
                Picker("Labels", selection: binding(\.labels)) {
                    ForEach(MenuBarLayout.Labels.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .settingsPicker().labelsHidden().fixedSize()
            }
        }
    }

    private func points(_ value: CGFloat) -> some View {
        Text("\(Int(value)) pt").font(Tokens.Typography.small.monospacedDigit()).foregroundStyle(Tokens.Palette.text2)
            .frame(width: 34, alignment: .trailing)
    }

    private func row<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        AdaptiveRow(title, content: content)
    }
}

/// A titled group of rows on a card, as the system's grouped settings look.
struct SettingsGroup<Content: View>: View {
    var title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(Tokens.Typography.h3).padding(.horizontal, 4)
            VStack(alignment: .leading, spacing: 0) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Tokens.Palette.surface.opacity(0.7), in: RoundedRectangle(cornerRadius: Tokens.Radius.md, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Tokens.Radius.md, style: .continuous).strokeBorder(Tokens.Palette.line, lineWidth: 1))
        }
    }
}

/// A label and a segmented picker for one appearance setting.
private struct LookRow<V: Hashable>: View {
    var title: String
    @Binding var selection: V
    var options: [V]
    var label: KeyPath<V, String>

    var body: some View {
        AdaptiveRow(title) {
            Picker(title, selection: $selection) {
                ForEach(options, id: \.self) { Text($0[keyPath: label]).tag($0) }
            }
            .settingsPicker().labelsHidden()
        }
    }
}

/// One menu bar item: on or off, its place, and how it draws.
private struct ItemRow: View {
    var settings: AppSettings
    var styles: StyleSettings
    var item: AppSettings.Item
    var index: Int
    @State var expanded = false
    @Environment(\.layoutDirection) private var layoutDirection

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Button { expanded.toggle() } label: {
                    // Points the reading direction's way when closed (mirrored right to left)
                    // and down when open.
                    Image(systemName: "chevron.forward")
                        .font(.system(size: 10, weight: .semibold))
                        .rotationEffect(.degrees(expanded ? (layoutDirection == .rightToLeft ? -90 : 90) : 0))
                        .frame(width: 14, height: 14)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Tokens.Palette.text3)
                .accessibilityLabel(expanded ? "Hide style" : "Show style")
                Image(systemName: item.module.symbol).symbolRenderingMode(.hierarchical)
                    .foregroundStyle(item.module.color).frame(width: 20)
                Text(item.module == .overview ? "Combined" : item.module.title)
                Spacer()
                Button { settings.move(item.module, by: -1) } label: { Image(systemName: "chevron.left") }
                    .buttonStyle(.borderless).disabled(index == 0)
                    .accessibilityLabel("Move \(item.module.settingsTitle) left")
                Button { settings.move(item.module, by: 1) } label: { Image(systemName: "chevron.right") }
                    .buttonStyle(.borderless).disabled(index == settings.items.count - 1)
                    .accessibilityLabel("Move \(item.module.settingsTitle) right")
                Toggle("", isOn: Binding(get: { item.enabled }, set: { settings.setEnabled(item.module, $0) }))
                    .toggleStyle(.switch).labelsHidden().controlSize(.small)
                    .accessibilityLabel("Show \(item.module.settingsTitle) in the menu bar")
            }
            if expanded {
                VStack(alignment: .leading, spacing: 10) {
                    if item.module == .overview {
                        ForEach(Array(styles.combined.enumerated()), id: \.offset) { cellIndex, spec in
                            CellEditor(spec: Binding(get: { styles.combined.indices.contains(cellIndex) ? styles.combined[cellIndex] : spec },
                                                     set: { styles.setCell(cellIndex, $0) }),
                                       metrics: ItemMetric.allCases,
                                       title: "\(cellIndex + 1)",
                                       onRemove: styles.combined.count > 1 ? { styles.removeCell(cellIndex) } : nil)
                        }
                        if styles.combined.count < StyleSettings.maxCells {
                            Button { styles.addCell() } label: { Label("Add cell", systemImage: "plus.circle") }
                                .buttonStyle(.borderless).controlSize(.small)
                        }
                    } else {
                        CellEditor(spec: Binding(get: { styles.item(item.module) }, set: { styles.setItem(item.module, $0) }),
                                   metrics: item.module.itemMetrics, title: nil, onRemove: nil)
                    }
                }
                .padding(.leading, 24)
            }
        }
    }
}

/// Metric, style and options for one cell.
private struct CellEditor: View {
    @Binding var spec: CellSpec
    var metrics: [ItemMetric]
    var title: String?
    var onRemove: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                if let title { Text(title).font(Tokens.Typography.smallSemibold).foregroundStyle(Tokens.Palette.text3).frame(width: 12) }
                if metrics.count > 1 {
                    Picker("Shows", selection: Binding(get: { spec.metric }, set: { spec = CellSpec($0, spec.style, options: spec.options) })) {
                        ForEach(metrics, id: \.self) { Text($0.title).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                }
                Picker("Style", selection: Binding(get: { spec.style }, set: { spec = CellSpec(spec.metric, $0, options: spec.options) })) {
                    ForEach(spec.metric.styles, id: \.self) { Text($0.title).tag($0) }
                }
                .labelsHidden().fixedSize()
                Spacer()
                if let onRemove {
                    Button(action: onRemove) { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless).accessibilityLabel("Remove \(title ?? "cell")")
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { cellOptions; Spacer(minLength: 0); colourPicker }
                VStack(alignment: .leading, spacing: 6) { HStack(spacing: 12) { cellOptions }; colourPicker }
            }
            .toggleStyle(.visibleCheckbox)
            .controlSize(.small)
            .padding(.leading, title == nil ? 0 : 20)
        }
        .controlSize(.small)
    }

    @ViewBuilder private var cellOptions: some View {
                if spec.metric != .pressure {
                    Toggle("Label", isOn: $spec.options.showLabel)
                    Toggle("Unit", isOn: $spec.options.showUnit)
                    if spec.style.numberIsOptional { Toggle("Number", isOn: $spec.options.showValue) }
                }
                Toggle("Compact", isOn: $spec.options.compact)
    }

    private var colourPicker: some View {
        Picker("Colour", selection: $spec.options.colour) {
            ForEach(ItemColour.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        .settingsPicker().labelsHidden().fixedSize()
        .help("Mono: always tinted by macOS. Tint: the graphic in its resource hue. Alerts: colour only when something needs a look.")
    }
}

/// The enabled items exactly as the menu bar draws them: the same renderer, widths, data and
/// colour rules, on a strip in the menu bar's current appearance.
struct MenuBarPreview: View {
    var settings: AppSettings
    /// About what macOS 27 leaves between two status items.
    static let systemGap: CGFloat = 12
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let feed = MenuBarPreviewFeed.shared
        let dark = scheme == .dark
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua) ?? NSAppearance.currentDrawing()
        let styles = settings.appearance
        let images: [(id: Module, image: NSImage, width: CGFloat)] = StatusItemSpec.items(for: settings).map { entry in
            let content = entry.spec.content(feed.snapshot, health: feed.health, open: [], history: feed.history)
            let spec = entry.spec.fitted(to: content)
            return (entry.key, StatusItemRenderer.image(content, spec: spec, appearance: appearance, scale: 2), spec.width)
        }
        let _ = Look.observed
        let _ = styles.layout
        // Separate items get the gap macOS puts between status items.
        HStack(spacing: Self.systemGap) {
            Spacer(minLength: 0)
            ForEach(images, id: \.id) { entry in
                Group {
                    if entry.image.isTemplate {
                        Image(nsImage: entry.image).renderingMode(.template).foregroundStyle(dark ? Color.white : Color.black)
                    } else {
                        Image(nsImage: entry.image)
                    }
                }
                .frame(width: entry.width, height: Tokens.MenuBar.height)
                .help("\(entry.width.formatted()) pt")
            }
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .frame(height: 30)
        .clipped()
        .background(dark ? Color.black.opacity(0.55) : Color.white.opacity(0.7), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Tokens.Palette.line, lineWidth: 1))
        .accessibilityElement()
        .accessibilityLabel("Menu bar preview")
    }
}
