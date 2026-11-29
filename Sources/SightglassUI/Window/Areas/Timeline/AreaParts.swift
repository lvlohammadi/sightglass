import SightglassInsights
import SwiftUI

/// Shared bits of the Timeline, Apps, Insights and Alerts areas.

/// A titled card section.
struct AreaSection<Content: View>: View {
    var title: String
    var trailing: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).capStyle()
                Spacer()
                if let trailing { Text(trailing).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3) }
            }
            content
        }
        .padding(.vertical, Tokens.Space.cardPad)
        .padding(.horizontal, Tokens.Space.cardPadH)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}

/// The state line of an area: loading, empty, unavailable or stale, never a blank or a zero.
struct AreaPhaseNote: View {
    var phase: AreaPhase
    var body: some View {
        switch phase {
        case .loading: QuietNote(text: "Reading recorded history…")
        case .empty(let text): QuietNote(text: text)
        case .unavailable(let reason): Chip(text: reason, style: .warn)
        case .stale(let since): Chip(text: "stale since \(since.formatted(date: .omitted, time: .shortened))", style: .warn)
        case .ready: EmptyView()
        }
    }
}

/// A fact as "label value", with the value's ≈ when estimated; a missing fact is a dash.
struct FactLabel: View {
    var label: String
    var fact: Fact?
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3)
            Text(fact?.text ?? "—").font(Tokens.Typography.figure(15)).foregroundStyle(fact == nil ? Tokens.Palette.text3 : Tokens.Palette.text1)
                .monospacedDigit()
        }
    }
}

extension Date {
    /// "14:02" or "Nov 28 14:02" when not today.
    var areaClock: String {
        Calendar.current.isDateInToday(self) ? formatted(date: .omitted, time: .shortened)
            : formatted(.dateTime.month(.abbreviated).day().hour().minute())
    }
}
