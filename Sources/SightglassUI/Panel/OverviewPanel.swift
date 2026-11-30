import SightglassEngine
import SwiftUI

/// The combined item's panel: `design/Main.dc.html`.
struct OverviewPanel: View {
    var model: AppModel
    var coordinator: PanelCoordinator
    /// Starts in edit mode (the screenshot tool).
    var startEditing = false
    /// A layout to show instead of the saved one (the screenshot tool).
    var layoutOverride: PanelLayout? = nil
    /// The layout being edited; nil while the panel shows the saved one. Done saves it.
    @State private var draft: PanelLayout?

    var body: some View {
        let styles = model.settings.appearance
        VStack(alignment: .leading, spacing: Look.current.sectionGap) {
            header
            if let draft {
                PanelLayoutEditor(layout: Binding(get: { draft }, set: { self.draft = $0 }))
                HStack {
                    Button("Reset to default") { self.draft = .standard }
                    Spacer()
                    Button("Cancel") { self.draft = nil }
                        .keyboardShortcut(.cancelAction)
                }
                .buttonStyle(.plain).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2)
                .padding(.horizontal, 4)
            } else {
                PanelLayoutContent(layout: layoutOverride ?? styles.panelLayout, model: model, coordinator: coordinator)
            }
        }
        .padding(Look.current.panelPadding)
        .frame(width: coordinator.panelWidth(.overview), alignment: .topLeading)
        .onAppear { if startEditing { draft = layoutOverride ?? styles.panelLayout } }
    }

    private var header: some View {
        let status = model.statusLine
        return HStack(spacing: 9) {
            GlyphView(health: model.health, size: 18,
                      level: Double(GlyphLevel.step(GlyphLevel.pressure(cpu: model.snapshot?.cpu.total.value, memory: model.snapshot?.memory.pressure.value,
                                                                         thermal: model.snapshot?.thermal.pressure.value))) / Double(GlyphLevel.steps),
                      wave: GlyphLevel.wave(cpu: model.snapshot?.cpu.total.value), settles: true)
                .frame(width: 26, height: 26)
                .background(Tokens.Palette.card2, in: RoundedRectangle(cornerRadius: Tokens.Radius.sm, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Tokens.Radius.sm, style: .continuous).strokeBorder(Tokens.Palette.line, lineWidth: 1))
            VStack(alignment: .leading, spacing: 1) {
                Text("This Mac").font(Tokens.Typography.h3)
                HStack(spacing: 5) {
                    if status.tone == .warn || status.tone == .crit { PulseDot(color: status.tone == .crit ? Tokens.Palette.crit : Tokens.Palette.warn) }
                    Text(status.text)
                }
                .font(Tokens.Typography.small)
                .foregroundStyle(status.tone == .warn ? Tokens.Palette.warn : status.tone == .crit ? Tokens.Palette.crit : Tokens.Palette.text2)
            }
            .accessibilityElement(children: .combine)
            Spacer()
            if let draft {
                Button("Done") {
                    model.settings.appearance.panelLayout = draft
                    self.draft = nil
                }
                .buttonStyle(.plain).font(Tokens.Typography.smallSemibold).foregroundStyle(Tokens.Palette.accentText)
                .keyboardShortcut(.defaultAction)
            } else {
                // The same pin the module panels have: keeps the overview open as a floating window.
                let pinned = coordinator.isPinned(.overview)
                IconButton(symbol: pinned ? "pin.fill" : "pin",
                           label: pinned ? String(localized: "Unpin: close this floating panel when you click elsewhere")
                                         : String(localized: "Keep this panel open as a floating window")) {
                    coordinator.setPinned(.overview, !pinned)
                }
                IconButton(symbol: "slider.horizontal.below.rectangle", label: String(localized: "Edit this panel")) {
                    draft = model.settings.appearance.panelLayout
                }
                IconButton(symbol: "macwindow", label: String(localized: "Open the main window")) { coordinator.openInWindow(.overview) }
                IconButton(symbol: "gearshape", label: String(localized: "Settings")) {
                    coordinator.closeAll()
                    coordinator.actions?.openSettings()
                }
            }
        }
    }
}

/// One of the four vitals cards in the overview panel (DESIGN.md 16.3): title and note, the
/// value, a small ring at the top right, and the last minute as a graph across the lower half,
/// flush with the card's edges. Opens that module's panel.
struct VitalCard: View {
    var module: Module
    var title: String
    var note: String = ""
    var chip: Chip? = nil
    var chipHelp: String = String(localized: "Memory pressure")
    var shown: Shown
    /// The 0...1 level the ring shows; nil leaves the ring empty.
    var level: Double? = nil
    var sub: String?
    var values: [Double?]
    var ceiling: Double? = 1
    var color: Color
    var prefix: String = ""
    var coordinator: PanelCoordinator
    /// The graph's height; nil is the card's own (34 compact, 44 regular density).
    var graphHeight: CGFloat? = nil

    var body: some View {
        let graphHeight: CGFloat = self.graphHeight ?? (Look.current.isCompact ? 34 : 44)
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .top, spacing: 6) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(title).capStyle().lineLimit(1).fixedSize()
                        if let chip { chip.help(chipHelp) } else {
                            Text(note).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3).lineLimit(1)
                        }
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        if !prefix.isEmpty { Text(prefix.trimmingCharacters(in: .whitespaces)).font(Tokens.Typography.mid).accessibilityHidden(true) }
                        ValueText(shown: shown, font: prefix.isEmpty ? Tokens.Typography.big : Tokens.Typography.mid,
                                  size: prefix.isEmpty ? 30 : 20, tracking: prefix.isEmpty ? Tokens.Typography.bigTracking : Tokens.Typography.midTracking)
                    }
                    .frame(height: 34, alignment: .bottomLeading)
                }
                Spacer(minLength: 0)
                RingGauge(value: level, color: color, lineWidth: 3.5, estimated: shown.state == .estimated)
                    .frame(width: 24, height: 24)
                    .padding(.top, 1)
            }
            Text(sub ?? " ").font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2).lineLimit(1)
                .monospacedDigit().fontDesign(Look.current.fontDesign)
            // Until a minute has been recorded the graph spans what there is, so a card opened
            // just after launch is not empty on its left.
            let recent = Array(values.suffix(60))
            Sparkline(values: recent, color: color, ceiling: ceiling, slots: min(max(recent.count, 2), 60), fillOpacity: 0.34)
                .frame(height: graphHeight)
                .padding(.horizontal, -12)
                .padding(.top, 4)
        }
        .padding(.top, 10)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(radius: 12)
        .contentShape(Rectangle())
        .onTapGesture { coordinator.replace(.overview, with: module) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title): \(shown.spoken())" + (sub.map { ", \($0)" } ?? ""))
        .accessibilityAddTraits(.isButton)
    }
}
