import SightglassEngine
import SwiftUI

/// The image a moment exports as: graph, top owners, figures and the time range.
struct ShareCard: View {
    let moment: ShareMoment

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text(moment.title).font(Tokens.Typography.h2).foregroundStyle(Tokens.Palette.text1)
                Spacer()
                Text(Self.range(moment)).font(Tokens.Typography.small).monospacedDigit().foregroundStyle(Tokens.Palette.text3)
            }
            if !moment.cpu.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("CPU").capStyle()
                    ShareGraph(moment: moment).frame(height: 96)
                }
            }
            if !moment.figures.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 20) {
                    ForEach(Array(moment.figures.enumerated()), id: \.offset) { _, figure in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(figure.label).capStyle()
                            ValueText(shown: Shown(text: figure.text, unit: figure.unit, state: figure.estimated ? .estimated : .measured),
                                      font: Tokens.Typography.figure(17), size: 17, tracking: 0)
                        }
                    }
                }
            }
            if !moment.owners.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Who used the CPU").capStyle()
                    ForEach(Array(moment.owners.enumerated()), id: \.offset) { index, owner in
                        HStack(spacing: 8) {
                            Text(owner.name ?? String(localized: "Owner \(index + 1)"))
                                .font(Tokens.Typography.body).foregroundStyle(Tokens.Palette.text1).lineLimit(1)
                                .frame(width: 150, alignment: .leading)
                            UsageBar(fraction: owner.share, color: Tokens.Palette.cpu)
                            Text(Format.percent(owner.share) + "%")
                                .font(Tokens.Typography.smallSemibold).monospacedDigit().foregroundStyle(Tokens.Palette.text2)
                                .frame(width: 40, alignment: .trailing)
                        }
                    }
                }
            }
            HStack {
                Text("Sightglass").font(Tokens.Typography.caption).foregroundStyle(Tokens.Palette.text3)
                Spacer()
            }
        }
        .padding(20)
        .frame(width: 520)
        .background(Tokens.Palette.surface, in: RoundedRectangle(cornerRadius: Tokens.Radius.lg, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: Tokens.Radius.lg, style: .continuous))
    }

    static func range(_ moment: ShareMoment) -> String {
        let day = DateFormatter()
        day.dateStyle = .medium
        day.timeStyle = .short
        let time = DateFormatter()
        time.dateStyle = .none
        time.timeStyle = .short
        return "\(day.string(from: moment.start)) – \(time.string(from: moment.end))"
    }
}

/// Average line over a min–max band; never joined across a gap.
struct ShareGraph: View {
    let moment: ShareMoment

    var body: some View {
        Canvas { context, size in
            let start = moment.start.timeIntervalSince1970
            let span = max(1, moment.end.timeIntervalSince(moment.start))
            func x(_ date: Date) -> CGFloat { CGFloat((date.timeIntervalSince1970 - start) / span) * size.width }
            func y(_ value: Double) -> CGFloat { size.height * (1 - CGFloat(min(1, max(0, value)))) }
            var segments: [[ShareMoment.Point]] = [[]]
            for point in moment.cpu {
                let broken = moment.gaps.contains { gap in
                    guard let last = segments.last?.last else { return false }
                    return gap.start >= last.start && gap.start < point.start
                }
                if broken { segments.append([]) }
                segments[segments.count - 1].append(point)
            }
            for segment in segments where !segment.isEmpty {
                // The band spans exactly the line's points (step midpoints), so it never sticks out
                // past the line as a box; a lone point has no band.
                if segment.count > 1 {
                    var band = Path()
                    for (i, p) in segment.enumerated() {
                        let point = CGPoint(x: x(p.start.addingTimeInterval(p.seconds / 2)), y: y(p.maximum))
                        if i == 0 { band.move(to: point) } else { band.addLine(to: point) }
                    }
                    for p in segment.reversed() { band.addLine(to: CGPoint(x: x(p.start.addingTimeInterval(p.seconds / 2)), y: y(p.minimum))) }
                    band.closeSubpath()
                    context.fill(band, with: .color(Tokens.Palette.cpu.opacity(0.18)))
                }
                var line = Path()
                for (i, p) in segment.enumerated() {
                    let point = CGPoint(x: x(p.start.addingTimeInterval(p.seconds / 2)), y: y(p.average))
                    if i == 0 { line.move(to: point) } else { line.addLine(to: point) }
                }
                context.stroke(line, with: .color(Tokens.Palette.cpu), lineWidth: 1.6)
            }
            var base = Path()
            base.move(to: CGPoint(x: 0, y: size.height - 0.5))
            base.addLine(to: CGPoint(x: size.width, y: size.height - 0.5))
            context.stroke(base, with: .color(Tokens.Palette.line), lineWidth: 1)
        }
        .accessibilityLabel("CPU over the selected stretch")
    }
}

/// Share a moment (DESIGN 15.8): exports the selected stretch as an image or JSON, written
/// only where the user chooses. Place it in a range header or beside a receipt.
struct ShareMomentButton: View {
    @Bindable var model: ShareMomentModel
    @State private var open = false
    @State private var error: String?

    var body: some View {
        IconButton(symbol: "square.and.arrow.up", label: String(localized: "Share this moment")) { open = true }
            .popover(isPresented: $open, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 10) {
                    Toggle("Hide app names", isOn: $model.hideNames).toggleStyle(.visibleCheckbox)
                    switch model.phase {
                    case .noHistory:
                        Text("No history recorded in this range").font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3)
                    case .unavailable(let reason):
                        Text("—").foregroundStyle(Tokens.Palette.text3).help(reason)
                    default:
                        HStack {
                            Button("Image…") { save(.image) }
                            Button("JSON…") { save(.json) }
                        }
                        .disabled(model.phase != .ready)
                    }
                    if let error { Text(error).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.crit) }
                }
                .padding(14)
                .task { if model.phase == .idle { await model.load() } }
            }
    }

    private func save(_ format: ShareMomentModel.Format) {
        do {
            open = false
            try model.export(format)
            error = nil
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
        }
    }
}
