import SwiftUI

/// One finished unit on a line: its outcome, its name and folder, the comparison with the run
/// of the same command before it, and its duration.
struct WorkUnitLine: View {
    var row: WorkUnitRow

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: row.symbol)
                .foregroundStyle(tint)
                .frame(width: 14)
                .help(row.outcomeHelp)
                .accessibilityLabel(row.outcomeText)
            Text(row.label).font(Tokens.Typography.bodyMedium).foregroundStyle(Tokens.Palette.text1).lineLimit(1).truncationMode(.middle)
            Text(row.place).foregroundStyle(Tokens.Palette.text3).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 6)
            if case .failed = row.outcome {
                Chip(text: row.outcomeText, style: .crit, height: 16).help(row.outcomeHelp)
            }
            if let comparison = row.comparison {
                Text(comparison.inline).monospacedDigit().foregroundStyle(Tokens.Palette.text2).lineLimit(1).fixedSize()
                    .help(row.comparisonHelp)
            }
            InlineValue(shown: row.duration).fixedSize().frame(minWidth: 52, alignment: .trailing)
        }
        .font(Tokens.Typography.small)
        // As tall as the rows of the panel's other lists.
        .frame(minHeight: 28)
        .padding(.horizontal, 4)
        .accessibilityElement(children: .combine)
    }

    private var tint: Color {
        switch row.outcome {
        case .succeeded: Tokens.Palette.ok
        case .failed: Tokens.Palette.crit
        case .unknown: Tokens.Palette.text3
        }
    }
}
