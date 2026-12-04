import SightglassEngine
import SwiftUI

/// A receipt (DESIGN 15.5): what a finished piece of work cost, beside the previous similar run.
/// `.card` for lists and panels, `.sheet` for the full receipt.
struct ReceiptView: View {
    enum Style { case card, sheet }

    let unit: ReceiptUnit
    @Bindable var model: ReceiptModel
    var style: Style = .card

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            switch model.phase {
            case .idle, .loading:
                Text("…").font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3)
            case .noHistory:
                Text("No history recorded for this span").font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3)
            case .unavailable(let reason):
                Text("—").font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3).help(reason)
            case .ready:
                if style == .card { card } else { sheet }
            }
        }
        .padding(.horizontal, Tokens.Space.cardPadH)
        .padding(.vertical, Tokens.Space.cardPad)
        .card()
        .task { if model.phase == .idle { await model.load() } }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: unit.kind.symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Tokens.Palette.accentText)
                .frame(width: 28, height: 28)
                .background(Tokens.Palette.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: Tokens.Radius.tile))
            VStack(alignment: .leading, spacing: 1) {
                Text(unit.title).font(Tokens.Typography.bodyMedium).foregroundStyle(Tokens.Palette.text1).lineLimit(1)
                Text(Self.span(unit.span)).font(Tokens.Typography.small).monospacedDigit().foregroundStyle(Tokens.Palette.text3)
            }
            Spacer(minLength: 6)
            Chip(text: unit.scope.title, style: .outline)
            ReceiptShareButton(receipt: model)
        }
    }

    private var card: some View {
        let rows = model.shownFigures(model.current)
        return VStack(alignment: .leading, spacing: 10) {
            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 10) {
                ForEach(0..<2, id: \.self) { line in
                    GridRow {
                        ForEach(0..<3, id: \.self) { column in
                            let row = rows[line * 3 + column]
                            VStack(alignment: .leading, spacing: 2) {
                                Text(row.label).capStyle()
                                ValueText(shown: row.shown, font: Tokens.Typography.figure(16), size: 16, tracking: 0)
                            }
                        }
                    }
                }
            }
            comparison
        }
    }

    @ViewBuilder private var comparison: some View {
        if let change = ReceiptModel.change(model.current?.coreSeconds ?? .unavailable(""), model.previous?.coreSeconds) {
            let percent = Int((change * 100).rounded())
            let sign = percent >= 0 ? "+" : "−"
            Chip(text: String(localized: "\(sign)\(abs(percent))% core time vs previous"),
                 style: percent > 15 ? .warn : (percent < -15 ? .ok : .plain))
        } else {
            Chip(text: String(localized: "No previous run"), style: .plain)
        }
    }

    private var sheet: some View {
        let now = model.shownFigures(model.current)
        let before = model.shownFigures(model.previous)
        return Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 9) {
            GridRow {
                Text("").capStyle()
                Text("This run").capStyle()
                Text("Previous").capStyle()
            }
            Divider().gridCellColumns(3)
            ForEach(Array(now.enumerated()), id: \.offset) { index, row in
                GridRow {
                    Text(row.label).font(Tokens.Typography.body).foregroundStyle(Tokens.Palette.text2)
                    ValueText(shown: row.shown, font: Tokens.Typography.figure(15), size: 15, tracking: 0)
                    ValueText(shown: model.previous == nil ? .dash(String(localized: "No previous run recorded")) : before[index].shown,
                              font: Tokens.Typography.figure(15), size: 15, tracking: 0)
                }
            }
        }
    }

    static func span(_ span: DateInterval) -> String {
        let f = DateFormatter()
        f.dateStyle = .none
        f.timeStyle = .short
        return "\(f.string(from: span.start))–\(f.string(from: span.end))"
    }
}
