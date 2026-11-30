import SightglassEngine
import SwiftUI
import UniformTypeIdentifiers

/// Edits a panel layout in place (DESIGN.md 16.7): one row per block with a drag handle, its
/// size, its options and remove; Add opens a picker grouped by module. Used in the combined
/// panel's edit mode and in Settings › Menu bar.
struct PanelLayoutEditor: View {
    @Binding var layout: PanelLayout
    @State private var adding = false
    @State private var options: PanelBlock.ID?
    @State private var dragging: PanelBlock.ID?
    /// The image renderer cannot draw drag sources; a snapshot leaves them out.
    @Environment(\.isSnapshot) private var isSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(layout.blocks) { block in
                if isSnapshot {
                    row(block)
                } else {
                    row(block)
                        .onDrag {
                            dragging = block.id
                            return NSItemProvider(object: block.id.uuidString as NSString)
                        }
                        .onDrop(of: [.text], delegate: BlockDrop(target: block.id, layout: $layout, dragging: $dragging))
                }
            }
            HStack {
                Button {
                    adding = true
                } label: {
                    Label("Add", systemImage: "plus")
                }
                .disabled(layout.blocks.count >= PanelLayout.maxBlocks)
                .popover(isPresented: $adding, arrowEdge: .bottom) {
                    BlockPicker { kind in
                        layout.add(kind)
                        adding = false
                    }
                }
                Spacer()
                Text("\(layout.blocks.count) of \(PanelLayout.maxBlocks)").font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3)
            }
            .buttonStyle(.plain).font(Tokens.Typography.smallSemibold).foregroundStyle(Tokens.Palette.accentText)
            .padding(.top, 4)
        }
    }

    /// Width of the S/M/L control, reserved on every row.
    static let sizeSlot: CGFloat = 108

    private func row(_ block: PanelBlock) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "line.3.horizontal").foregroundStyle(Tokens.Palette.text3)
                .help("Drag to reorder")
                .accessibilityHidden(true)
            Image(systemName: block.kind.symbol).foregroundStyle(block.kind.color).frame(width: 18)
                .accessibilityHidden(true)
            Text(block.kind.title).lineLimit(1).truncationMode(.tail).layoutPriority(1)
                .help(block.kind.title)
            Spacer(minLength: 4)
            // Fixed slots for the size control and the options button, so every row lines its
            // controls up in one column whether or not the block has them.
            Color.clear.frame(width: Self.sizeSlot, height: 1).overlay(alignment: .trailing) {
                if block.kind.sizes.count > 1 {
                    Segmented(options: block.kind.sizes.map { ($0, $0.short, true) },
                              selection: Binding(get: { block.size }, set: { var b = block; b.size = $0; layout.update(b) }),
                              label: String(localized: "Size"))
                        .fixedSize()
                        .help("Size: small, medium or large")
                }
            }
            Color.clear.frame(width: 18, height: 1).overlay {
                if block.kind.hasOptions {
                    Button {
                        options = block.id
                    } label: { Image(systemName: "slider.horizontal.3") }
                        .help("Options")
                        .accessibilityLabel(String(localized: "Options for \(block.kind.title)"))
                        .popover(isPresented: Binding(get: { options == block.id }, set: { if !$0 { options = nil } })) {
                            BlockOptions(block: block) { layout.update($0) }
                                .padding(14)
                                .frame(width: 260)
                        }
                }
            }
            Button {
                layout.remove(block.id)
            } label: { Image(systemName: "minus.circle.fill").foregroundStyle(Tokens.Palette.crit) }
                .accessibilityLabel(String(localized: "Remove \(block.kind.title)"))
        }
        .buttonStyle(.plain)
        .font(Tokens.Typography.small)
        .frame(height: 24)
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(dragging == block.id ? Tokens.Palette.card2 : Tokens.Palette.card, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Tokens.Palette.line, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: Text("Move up")) { layout.move(block.id, by: -1) }
        .accessibilityAction(named: Text("Move down")) { layout.move(block.id, by: 1) }
    }
}

/// Reorders while dragging over another row.
private struct BlockDrop: DropDelegate {
    var target: PanelBlock.ID
    @Binding var layout: PanelLayout
    @Binding var dragging: PanelBlock.ID?

    func dropEntered(info: DropInfo) {
        guard let dragging, dragging != target else { return }
        let from = layout.blocks.firstIndex { $0.id == dragging } ?? 0
        let to = layout.blocks.firstIndex { $0.id == target } ?? 0
        withAnimation(.snappy(duration: 0.15)) {
            if from < to {
                // Moving down: land after the target.
                let next = layout.blocks.indices.contains(to + 1) ? layout.blocks[to + 1].id : nil
                layout.move(dragging, before: next)
            } else {
                layout.move(dragging, before: target)
            }
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func performDrop(info: DropInfo) -> Bool { dragging = nil; return true }
}

/// The add picker: each module's blocks, then the general ones.
private struct BlockPicker: View {
    var pick: (PanelBlock.Kind) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(BlockModule.allCases, id: \.self) { module in
                    group(module.title, PanelBlock.Kind.choices(for: module))
                }
                group(String(localized: "General"), PanelBlock.Kind.choices(for: nil))
            }
            .padding(14)
        }
        .frame(width: 280, height: 420)
    }

    private func group(_ title: String, _ kinds: [PanelBlock.Kind]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).capStyle()
            ForEach(kinds, id: \.self) { kind in
                Button { pick(kind) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: kind.symbol).foregroundStyle(kind.color).frame(width: 18)
                        Text(kind.pickerTitle)
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .font(Tokens.Typography.small)
            }
        }
    }
}

/// Per-block options: a graph's series, style and range; an owner list's measure, rows and
/// apps or processes.
private struct BlockOptions: View {
    var block: PanelBlock
    var save: (PanelBlock) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(block.kind.title).font(Tokens.Typography.h3)
            switch block.kind {
            case .graph(let g):
                Picker("Series", selection: Binding(get: { g.series }, set: { var n = g; n.series = $0; set(.graph(n)) })) {
                    ForEach(GraphSeries.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Picker("Style", selection: Binding(get: { g.style }, set: { var n = g; n.style = $0; set(.graph(n)) })) {
                    Text("As in Appearance").tag(Look.GraphStyle?.none)
                    ForEach(Look.GraphStyle.allCases, id: \.self) { Text($0.title).tag(Look.GraphStyle?.some($0)) }
                }
                Picker("Range", selection: Binding(get: { g.range }, set: { var n = g; n.range = $0; set(.graph(n)) })) {
                    ForEach(GraphRange.allCases, id: \.self) { Text($0.label).tag($0) }
                }
            case .owners(let o):
                Picker("By", selection: Binding(get: { o.measure }, set: { var n = o; n.measure = $0; if $0 == .network { n.processes = false }; set(.owners(n)) })) {
                    ForEach(OwnerMeasureKind.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                if o.measure != .network {
                    Picker("Show", selection: Binding(get: { o.processes }, set: { var n = o; n.processes = $0; set(.owners(n)) })) {
                        Text("Apps").tag(false)
                        Text("Processes").tag(true)
                    }
                    .pickerStyle(.segmented)
                }
                Stepper(value: Binding(get: { o.rows }, set: { var n = o; n.rows = $0; set(.owners(n)) }), in: OwnersBlock.rowRange) {
                    Text("\(o.rows) rows")
                }
            default:
                EmptyView()
            }
        }
        .controlSize(.small)
    }

    private func set(_ kind: PanelBlock.Kind) {
        var b = block
        b.kind = kind
        save(b)
    }
}

extension PanelBlock.Kind {
    var hasOptions: Bool {
        switch self {
        case .graph, .owners: true
        default: false
        }
    }

    var module: BlockModule? {
        switch self {
        case .module(let m), .facts(let m): m
        case .graph(let g): g.series.module
        case .owners(let o):
            switch o.measure {
            case .cpu: .cpu
            case .memory: .memory
            case .network: .network
            case .energy: .power
            }
        case .finding, .internet, .devices, .essentials, .selfCost: nil
        }
    }

    var symbol: String {
        switch self {
        case .module(let m): m.symbol
        case .graph: "chart.xyaxis.line"
        case .owners: "list.bullet"
        case .facts: "list.dash"
        case .finding: "exclamationmark.bubble"
        case .internet: "wifi"
        case .devices: "headphones"
        case .essentials: "thermometer.medium"
        case .selfCost: "gauge.with.dots.needle.33percent"
        }
    }

    var color: Color { module?.color ?? Tokens.Palette.text2 }

    /// The title in the picker, where the module is already the group's heading.
    var pickerTitle: String {
        switch self {
        case .module: String(localized: "Summary card")
        case .graph(let g): String(localized: "Graph: \(g.series.title)")
        case .owners(let o): o.processes ? String(localized: "Top processes") : String(localized: "Top apps")
        case .facts: String(localized: "Facts")
        default: title
        }
    }
}
