import SightglassEngine
import SwiftUI

/// Battery impact as a list: each owner and the battery time its draw is costing, all marked ≈.
/// Shows nothing at all on mains power (the reason is in the help tag of an empty view).
struct BatteryImpactColumn: View {
    var model: BatteryImpactModel

    var body: some View {
        switch model.result {
        case .hidden(let reason):
            Color.clear.frame(width: 0, height: 0).help(reason).accessibilityHidden(true)
        case .shown(let rows):
            VStack(alignment: .leading, spacing: 6) {
                Text("Battery cost").capStyle()
                if rows.isEmpty {
                    Text("—").font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3).help("No owner is drawing measurable power")
                }
                ForEach(rows) { row in
                    HStack(spacing: 8) {
                        Text(row.name).font(Tokens.Typography.body).foregroundStyle(Tokens.Palette.text1).lineLimit(1)
                        Spacer(minLength: 8)
                        BatteryImpactLabel(minutes: row.minutes)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            // No card of its own: rows inset like the Temperatures rows above it.
            .padding(.horizontal, 4)
            .padding(.top, 6)
        }
    }
}

/// "≈ 38 min" for one owner's row in another list.
struct BatteryImpactLabel: View {
    var minutes: Double

    var body: some View {
        Text(BatteryImpact.marked(minutes: minutes))
            .font(Tokens.Typography.smallSemibold).monospacedDigit()
            .foregroundStyle(Tokens.Palette.text2)
            .accessibilityLabel("about \(BatteryImpact.text(minutes: minutes)) of battery")
    }
}
