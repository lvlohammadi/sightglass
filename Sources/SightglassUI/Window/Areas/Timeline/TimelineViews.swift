import SightglassEngine
import SightglassHistory
import SightglassInsights
import SwiftUI

/// The Timeline area's content: stacked lanes on one axis, then who was using the Mac at the
/// playhead, the selected stretch, and events in range (DESIGN 8.2, 7.1.1).
struct TimelineContent: View {
    @Bindable var vm: TimelineViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Segmented(options: TimelineRange.allCases.map { ($0, $0.rawValue, true) }, selection: $vm.range, label: String(localized: "Range"))
                    .frame(maxWidth: 360)
                Toggle("Previous period", isOn: $vm.showCompare).toggleStyle(.visibleCheckbox).font(Tokens.Typography.small)
                Spacer()
                if vm.pinned, let t = vm.playhead {
                    Chip(text: t.areaClock, style: .accent)
                    Button("Now") { vm.releasePlayhead() }.buttonStyle(.borderless).font(Tokens.Typography.smallSemibold)
                }
                AreaPhaseNote(phase: vm.phase)
            }
            TimelineLanes(vm: vm)
            // Two cards of one height side by side, then the events across the full width:
            // no column runs longer than the other.
            HStack(alignment: .top, spacing: 16) {
                PlayheadOwners(vm: vm).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                if vm.selection != nil {
                    StretchCard(vm: vm).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                } else {
                    TimelineEvents(vm: vm).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .environment(\.areaSectionFills, true)
            if vm.selection != nil { TimelineEvents(vm: vm) }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

/// The lanes with the shared playhead, selection, gaps and markers.
struct TimelineLanes: View {
    @Bindable var vm: TimelineViewModel
    @State private var dragStart: Double?
    @State private var dragNow: Double?
    @FocusState private var focused: Bool
    static let laneHeight: CGFloat = 64

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(lanes) { lane in
                LaneRow(lane: lane, value: vm.value(of: lane), loading: vm.data == nil, showCompare: vm.showCompare,
                        gaps: vm.data?.gaps ?? [], requestedStep: vm.range.step)
            }
            axis
        }
        .overlay(alignment: .topLeading) { interaction }
        .padding(Tokens.Space.cardPadH)
        .card()
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .overlay {
            RoundedRectangle(cornerRadius: Tokens.Radius.md, style: .continuous)
                .strokeBorder(Tokens.Palette.accent, lineWidth: FocusRing.width)
                .opacity(focused ? 1 : 0)
                .allowsHitTesting(false)
        }
        .onKeyPress(.leftArrow) { vm.step(-1); return .handled }
        .onKeyPress(.rightArrow) { vm.step(1); return .handled }
        .onKeyPress(.escape) { vm.releasePlayhead(); vm.clearSelection(); return .handled }
    }

    private var lanes: [Lane] {
        vm.data?.lanes ?? [Lane.Kind.cpu, .memory, .energy, .network, .temperature].map {
            Lane(kind: $0, title: Self.title($0), unit: .count, points: [], secondary: [], stack: [], compare: [], ceiling: 1, coarsestStep: 0)
        }
    }

    /// The lane's name while nothing is loaded yet, as the loaded lanes word it.
    static func title(_ kind: Lane.Kind) -> String {
        switch kind {
        case .cpu: String(localized: "CPU")
        case .memory: String(localized: "Memory")
        case .energy: String(localized: "Energy")
        case .network: String(localized: "Network")
        case .temperature: String(localized: "Temperature")
        }
    }

    private var axis: some View {
        VStack(spacing: 2) {
            ZStack(alignment: .topLeading) {
                Rectangle().fill(Tokens.Palette.line).frame(height: 1)
                AxisTicks(xs: (vm.data?.markers ?? []).map(\.x)).fill(Tokens.Palette.accent).frame(height: 8)
            }
            .frame(height: 8)
            .padding(.leading, LaneRow.labelWidth)
            HStack {
                Text(vm.data?.range.start.areaClock ?? "")
                Spacer()
                Text(vm.data.map { _ in String(localized: "now") } ?? "")
            }
            .font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3)
            .padding(.leading, LaneRow.labelWidth)
        }
    }

    /// Hover moves the playhead, a click pins it, a drag selects a stretch.
    private var interaction: some View {
        GeometryReader { proxy in
            let plot = CGRect(x: LaneRow.labelWidth, y: 0, width: max(1, proxy.size.width - LaneRow.labelWidth), height: proxy.size.height)
            ZStack(alignment: .topLeading) {
                if let a = dragStart, let b = dragNow {
                    Rectangle().fill(Tokens.Palette.accent.opacity(0.14))
                        .frame(width: abs(b - a) * plot.width, height: plot.height)
                        .offset(x: plot.minX + min(a, b) * plot.width)
                } else if let sel = vm.selection, let a = vm.x(of: sel.start), let b = vm.x(of: sel.end) {
                    Rectangle().fill(Tokens.Palette.accent.opacity(0.12))
                        .frame(width: max(1, (b - a) * plot.width), height: plot.height)
                        .offset(x: plot.minX + a * plot.width)
                }
                if let t = vm.playhead, let x = vm.x(of: t) {
                    VerticalMark(x: x).stroke(vm.pinned ? Tokens.Palette.accent : Tokens.Palette.text3, lineWidth: 1)
                        .frame(width: plot.width, height: plot.height).offset(x: plot.minX)
                }
                Color.clear.contentShape(Rectangle())
                    .frame(width: plot.width, height: plot.height).offset(x: plot.minX)
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let p): vm.hover(at: p.x / plot.width)
                        case .ended: vm.hover(at: nil)
                        }
                    }
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { g in
                            focused = true
                            let x = g.location.x / plot.width
                            if abs(g.translation.width) > 4 { dragStart = g.startLocation.x / plot.width; dragNow = x }
                        }
                        .onEnded { g in
                            if let a = dragStart, let b = dragNow { vm.select(from: a, to: b) } else { vm.pin(at: g.location.x / plot.width) }
                            dragStart = nil; dragNow = nil
                        })
            }
        }
        .padding(Tokens.Space.cardPadH)
    }
}

/// One lane: its label with the value at the playhead (or the latest), the graph, gaps hatched.
struct LaneRow: View {
    var lane: Lane
    var value: Double?
    var loading: Bool
    var showCompare: Bool
    var gaps: [AxisGap]
    var requestedStep: TimeInterval
    static let labelWidth: CGFloat = 132

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(lane.title).font(Tokens.Typography.smallSemibold).foregroundStyle(Tokens.Palette.text2)
                Text(shownValue).font(Tokens.Typography.figure(14)).monospacedDigit()
                    .foregroundStyle(shownValue == "—" ? Tokens.Palette.text3 : Tokens.Palette.text1)
                if !lane.band.isEmpty {
                    Text("band: usual here").font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3)
                }
                if lane.coarsestStep > requestedStep + 0.5 {
                    Text("step \(TimelineMath.stepLabel(lane.coarsestStep))").font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3)
                }
            }
            .frame(width: Self.labelWidth, alignment: .leading)
            graph.frame(height: TimelineLanes.laneHeight)
        }
    }

    private var shownValue: String {
        if let value { return Self.text(value, lane) }
        if loading { return "—" }
        return lane.points.last.map { Self.text($0.value, lane) } ?? "—"
    }

    /// Network lanes are rates; the rest use the fact units.
    static func text(_ value: Double, _ lane: Lane) -> String {
        lane.kind == .network ? Format.rate(bytesPerSecond: value).text : FactFormat.text(value, lane.unit)
    }

    private var color: Color {
        switch lane.kind {
        case .cpu: Tokens.Palette.cpu
        case .memory: Tokens.Palette.memory
        case .energy: Tokens.Palette.power
        case .network: Tokens.Palette.network
        case .temperature: Tokens.Palette.temperature
        }
    }

    @ViewBuilder private var graph: some View {
        ZStack {
            Rectangle().fill(Tokens.Palette.card)
            BaselineBandView(steps: lane.band, color: color)
            if !lane.stack.isEmpty {
                // Back to front: the highest cumulative layer first, each lower layer over it.
                ForEach(Array(lane.stack.enumerated().reversed()), id: \.element.id) { index, layer in
                    LaneArea(points: layer.tops, gaps: gaps).fill(color.opacity(layer.owner == nil ? 0.14 : HistoryGraph.opacities[min(index, 3)]))
                }
            } else {
                LaneBand(points: lane.points, gaps: gaps).fill(color.opacity(0.14))
                LaneArea(points: lane.points, gaps: gaps).fill(color.opacity(0.22))
            }
            if !lane.secondary.isEmpty { LaneArea(points: lane.secondary, gaps: gaps).fill(color.opacity(0.45)) }
            LaneLine(points: lane.points, gaps: gaps).stroke(color, style: StrokeStyle(lineWidth: 1.4, lineJoin: .round))
            if showCompare, !lane.compare.isEmpty {
                LaneLine(points: lane.compare).stroke(Tokens.Palette.text3, style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
            }
            GapHatch(gaps: gaps).stroke(Tokens.Palette.line2, lineWidth: 1)
            if lane.isEmpty, !loading {
                Text("not recorded").font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Tokens.Radius.xs))
        .accessibilityElement()
        .accessibilityLabel("\(lane.title) \(shownValue)")
    }
}

/// Who was using the Mac at the playhead.
struct PlayheadOwners: View {
    var vm: TimelineViewModel
    var body: some View {
        AreaSection(title: String(localized: "At the playhead"), trailing: vm.playhead?.areaClock) {
            let rows = vm.playheadRows
            if vm.playhead == nil {
                QuietNote(text: String(localized: "Point at the lanes; click to pin."))
            } else if rows.isEmpty {
                QuietNote(text: String(localized: "Nothing recorded at this moment."))
            } else {
                ForEach(rows) { row in
                    HStack {
                        Text(row.name).font(Tokens.Typography.body).foregroundStyle(Tokens.Palette.text1).lineLimit(1)
                        Spacer()
                        Text(FactFormat.text(row.cores, .shareOfCore)).font(Tokens.Typography.mono).foregroundStyle(Tokens.Palette.text2)
                        UsageBar(fraction: row.share, color: Tokens.Palette.cpu).frame(width: 60)
                    }
                }
            }
        }
    }
}

/// The summary of the dragged stretch.
struct StretchCard: View {
    var vm: TimelineViewModel
    var body: some View {
        AreaSection(title: String(localized: "Selected stretch"), trailing: vm.selection.map { "\($0.start.areaClock)–\($0.end.areaClock)" }) {
            if let data = vm.data, let selection = vm.selection {
                Menu("Export") {
                    ForEach(TimelineExport.Format.allCases, id: \.self) { format in
                        Button(format.rawValue.uppercased() + "…") { _ = try? TimelineExport.save(data, range: selection, format: format) }
                    }
                }
                .menuStyle(.borderlessButton).fixedSize().font(Tokens.Typography.smallSemibold)
            }
            if let s = vm.summary {
                Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 10) {
                    GridRow {
                        FactLabel(label: String(localized: "CPU average"), fact: s.cpuAverage)
                        FactLabel(label: String(localized: "Peak"), fact: s.cpuPeak)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Core-time").font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3)
                            Text(s.coreTime.map { StretchCard.coreMinutes($0.value) } ?? "—").font(Tokens.Typography.figure(15)).monospacedDigit()
                        }
                    }
                    GridRow {
                        FactLabel(label: String(localized: "Energy"), fact: s.energy)
                        FactLabel(label: String(localized: "Network"), fact: s.traffic)
                        FactLabel(label: String(localized: "Hottest"), fact: s.hottest)
                    }
                }
                if let peak = s.cpuPeak?.at { Text("Peak at \(peak.areaClock)").font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3) }
                if let lead = s.leadingOwner {
                    Text("\(lead.name) led with \(FactFormat.text(lead.share, .fraction)) of CPU")
                        .font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2)
                }
            } else {
                QuietNote(text: String(localized: "Summing the stretch…"))
            }
        }
    }
}

extension StretchCard {
    /// "89 core-minutes" (DESIGN 7.1.1), "<1 core-minute" for a trace.
    static func coreMinutes(_ seconds: Double) -> String {
        let minutes = seconds / 60
        return Format.fixed(minutes, decimals: minutes < 10 ? 1 : 0) + (minutes >= 0.95 && minutes < 1.05 ? String(localized: " core-minute") : String(localized: " core-minutes"))
    }
}

/// Markers in range, newest first; clicking one moves the playhead there.
struct TimelineEvents: View {
    var vm: TimelineViewModel
    var body: some View {
        let events = vm.data?.events ?? []
        AreaSection(title: String(localized: "Events in range"), trailing: events.isEmpty ? nil : "\(events.count)") {
            if events.isEmpty {
                QuietNote(text: vm.data == nil ? "—" : String(localized: "No events in this range."))
            } else {
                ForEach(Array(events.prefix(12).enumerated()), id: \.offset) { _, e in
                    Button {
                        if let x = vm.x(of: e.time) { vm.pin(at: x) }
                    } label: {
                        HStack(spacing: 8) {
                            Text(e.time.areaClock).font(Tokens.Typography.mono).foregroundStyle(Tokens.Palette.text3)
                            Text(TimelineEvents.label(e)).font(Tokens.Typography.body).foregroundStyle(Tokens.Palette.text1).lineLimit(1)
                            Spacer()
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    static func label(_ m: Marker) -> String {
        let who = m.owner?.name
        switch m.kind {
        case .launch:
            let app = who ?? String(localized: "An app")
            return String(localized: "\(app) launched")
        case .thermalChange: return m.detail.isEmpty ? String(localized: "Thermal state changed") : m.detail
        case .finding: return m.detail.isEmpty ? String(localized: "Finding") : m.detail
        case .clockChange: return String(localized: "Clock changed")
        case .alert: return m.detail.isEmpty ? String(localized: "Alert") : m.detail
        case .drop: return m.detail.isEmpty ? String(localized: "Internet dropped") : m.detail
        case .spike: return m.detail.isEmpty ? String(localized: "CPU spike") + (who.map { " · \($0)" } ?? "") : m.detail
        }
    }
}
