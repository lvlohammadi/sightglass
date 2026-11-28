import SightglassEngine
import SwiftUI

/// Which area the main window shows. Shared with the controller so panels can open an area.
@MainActor @Observable
final class WindowState {
    var area: WindowArea = .overview
}

/// The main window: a glass sidebar of areas and the selected area. Secondary to the
/// menu bar: every area here is also reachable from a panel.
struct MainWindowView: View {
    var model: AppModel
    var coordinator: PanelCoordinator
    @Bindable var state: WindowState

    var body: some View {
        HStack(spacing: 0) {
            Sidebar(model: model, state: state)
                .frame(width: Tokens.Space.sidebarWidth)
            Rectangle().fill(Tokens.Palette.line).frame(width: 1)
            VStack(spacing: 0) {
                TitleBar(model: model, area: state.area)
                Hairline()
                ScrollView {
                    content
                        .padding(Tokens.Space.windowPad)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
            .background(Tokens.Palette.surface)
        }
        .frame(minWidth: 980, minHeight: 640)
        .environment(\.isInWindow, true)
    }

    @ViewBuilder private var content: some View {
        switch state.area {
        case .overview: OverviewView(model: model, state: state)
        case .cpu: CPUDetailView(model: model)
        case .memory: MemoryDetailView(model: model, coordinator: coordinator)
        case .network: NetworkPanel(model: model, coordinator: coordinator)
        case .disk: DiskPanel(model: model, coordinator: coordinator)
        case .power: PowerPanel(model: model, coordinator: coordinator)
        default: EmptyView()
        }
    }
}

private struct TitleBar: View {
    var model: AppModel
    var area: WindowArea

    var body: some View {
        HStack(spacing: 10) {
            if area != .overview {
                Text("Overview ›").font(Tokens.Typography.h2).fontWeight(.medium).foregroundStyle(Tokens.Palette.text3)
            }
            Text(area.title).font(Tokens.Typography.h2).foregroundStyle(Tokens.Palette.text1)
            Spacer()
            if let m = model.snapshot?.machine {
                Chip(text: "\(m.modelName) · \(m.shortChip) · \(Format.bytes(m.memoryBytes).text)", style: .outline)
            }
            IconButton(symbol: model.isPaused ? "play.fill" : "pause.fill", label: model.isPaused ? "Resume recording" : "Pause recording") {
                model.setPaused(!model.isPaused)
            }
        }
        .padding(.horizontal, 22)
        .frame(height: 52)
    }
}

private struct Sidebar: View {
    var model: AppModel
    @Bindable var state: WindowState

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Spacer()
                Text("Sightglass").font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3)
            }
            .frame(height: 28)
            group([.overview, .cpu, .memory, .network, .disk, .power], title: nil)
            group([.timeline, .apps, .insights, .developer, .ai], title: "Later milestones")
            Spacer()
            recordingCard
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 14)
        .background(.ultraThinMaterial)
    }

    private func group(_ areas: [WindowArea], title: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if let title { Text(title).capStyle().padding(.horizontal, 10).padding(.bottom, 4) }
            ForEach(areas) { area in
                let on = state.area == area
                Button {
                    if area.isAvailable { state.area = area }
                } label: {
                    HStack(spacing: 9) {
                        Image(systemName: area.symbol)
                            .font(.system(size: 13))
                            .foregroundStyle(on ? Tokens.Palette.accentText : Tokens.Palette.text2)
                            .frame(width: 18)
                        Text(area.title).font(Tokens.Typography.bodyMedium)
                            .foregroundStyle(area.isAvailable ? Tokens.Palette.text1 : Tokens.Palette.text3)
                        Spacer()
                        if !area.isAvailable { Text("Later").font(Tokens.Typography.chip).foregroundStyle(Tokens.Palette.text3) }
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 32)
                    .background(on ? Tokens.Palette.card2 : .clear, in: RoundedRectangle(cornerRadius: Tokens.Radius.sm, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Tokens.Radius.sm, style: .continuous).strokeBorder(on ? Tokens.Palette.line : .clear, lineWidth: 1))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!area.isAvailable)
                .help(area.isAvailable ? "" : "\(area.title) is planned for a later milestone")
                .accessibilityAddTraits(on ? .isSelected : [])
                .keyboardShortcut(shortcut(area), modifiers: .command)
            }
        }
    }

    private func shortcut(_ area: WindowArea) -> KeyEquivalent {
        switch area {
        case .overview: "1"
        case .cpu: "2"
        case .memory: "3"
        case .network: "4"
        case .disk: "5"
        case .power: "6"
        default: "0"
        }
    }

    private var recordingCard: some View {
        let cost = model.snapshot?.selfCost
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                if model.isPaused {
                    Circle().fill(Tokens.Palette.text3).frame(width: 7, height: 7)
                    Text("Paused").fontWeight(.semibold).foregroundStyle(Tokens.Palette.text1)
                } else {
                    PulseDot(color: Tokens.Palette.ok)
                    Text("Sampling").fontWeight(.semibold).foregroundStyle(Tokens.Palette.text1)
                }
            }
            Text("Own cost \(Shown.from(cost?.cpu ?? .unavailable(""), unit: "%") { String(format: "%.1f", $0 * 100) }.inline) CPU · \(Shown.bytes(cost?.footprintBytes ?? .unavailable("")).inline)")
            Text("Last hour kept in memory; history on disk comes next").foregroundStyle(Tokens.Palette.text3)
        }
        .font(Tokens.Typography.small)
        .foregroundStyle(Tokens.Palette.text2)
        .padding(.vertical, 10).padding(.horizontal, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}
