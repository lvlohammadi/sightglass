import SightglassEngine
import SightglassInsights
import SwiftUI

/// Shared bits of the Timeline, Apps, Insights and Alerts areas.

/// A titled card section.
struct AreaSection<Content: View>: View {
    @Environment(\.areaSectionFills) private var fills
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
        // In a row that asks for it, fills the row's height so cards side by side share one height.
        .frame(maxWidth: .infinity, maxHeight: fills ? .infinity : nil, alignment: .topLeading)
        .card()
    }
}

extension EnvironmentValues {
    /// Set on a row of cards (with `.fixedSize(horizontal: false, vertical: true)`) to give them one height.
    @Entry var areaSectionFills = false
}

/// The state line of an area: loading, empty, unavailable or stale, never a blank or a zero.
struct AreaPhaseNote: View {
    var phase: AreaPhase
    var body: some View {
        switch phase {
        case .loading: QuietNote(text: String(localized: "Reading recorded history…"))
        case .empty(let text): QuietNote(text: text)
        case .unavailable(let reason): Chip(text: reason, style: .warn)
        case .stale(let since): Chip(text: String(localized: "stale since \(since.formatted(date: .omitted, time: .shortened))"), style: .warn)
        case .ready: EmptyView()
        }
    }
}

/// A fact as "label value", with the value's ≈ when estimated; a missing fact is a dash.
struct FactLabel: View {
    var label: String
    var fact: Fact?

    /// The fact's text; moments read as a local clock time, not the JSON timestamp.
    static func text(_ fact: Fact) -> String {
        guard fact.unit == .date else { return fact.text }
        return (fact.estimated ? "≈ " : "") + Date(timeIntervalSince1970: fact.value).areaClock
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3)
            Text(fact.map { Format.unbreakable(FactLabel.text($0)) } ?? "—").font(Tokens.Typography.figure(15)).foregroundStyle(fact == nil ? Tokens.Palette.text3 : Tokens.Palette.text1)
                .monospacedDigit().lineLimit(1).fixedSize()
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
