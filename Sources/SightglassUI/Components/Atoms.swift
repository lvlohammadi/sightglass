import SightglassEngine
import SwiftUI

// MARK: Three-state value text

/// What a reading looks like once formatted: the text, its unit, and which of
/// the three states it is in.
struct Shown: Equatable {
    enum State: Equatable { case measured, estimated, unavailable(String) }
    var text: String
    var unit: String = ""
    var state: State = .measured

    static func dash(_ reason: String) -> Shown { Shown(text: "—", unit: "", state: .unavailable(reason)) }

    /// Formats a reading, keeping its state.
    static func from<T>(_ reading: Reading<T>, unit: String = "", _ format: (T) -> String) -> Shown {
        switch reading {
        case .measured(let v): Shown(text: format(v), unit: unit, state: .measured)
        case .estimated(let v): Shown(text: format(v), unit: unit, state: .estimated)
        case .unavailable(let reason): .dash(reason)
        }
    }

    static func percent(_ reading: Reading<Double>) -> Shown { from(reading, unit: "%") { Format.percent($0) } }

    static func bytes(_ reading: Reading<UInt64>) -> Shown {
        switch reading {
        case .measured(let v): let q = Format.bytes(v).panel; return Shown(text: q.value, unit: q.unit, state: .measured)
        case .estimated(let v): let q = Format.bytes(v).panel; return Shown(text: q.value, unit: q.unit, state: .estimated)
        case .unavailable(let reason): return .dash(reason)
        }
    }

    static func rate(_ reading: Reading<Double>) -> Shown {
        switch reading {
        case .measured(let v): let q = Format.rate(bytesPerSecond: v).panel; return Shown(text: q.value, unit: q.unit, state: .measured)
        case .estimated(let v): let q = Format.rate(bytesPerSecond: v).panel; return Shown(text: q.value, unit: q.unit, state: .estimated)
        case .unavailable(let reason): return .dash(reason)
        }
    }

    static func watts(_ reading: Reading<Double>) -> Shown {
        switch reading {
        case .measured(let v): let q = Format.power(v); return Shown(text: q.value, unit: q.unit, state: .measured)
        case .estimated(let v): let q = Format.power(v); return Shown(text: q.value, unit: q.unit, state: .estimated)
        case .unavailable(let reason): return .dash(reason)
        }
    }
    static func celsius(_ reading: Reading<Double>) -> Shown { from(reading, unit: "°C") { String(Int($0.rounded())) } }

    /// "23 percent", "about 14 watts", "unavailable: reason".
    func spoken(_ unitWord: String? = nil) -> String {
        switch state {
        case .measured: return "\(text) \(unitWord ?? unit)"
        case .estimated: return "about \(text) \(unitWord ?? unit)"
        case .unavailable(let reason): return reason.isEmpty ? "unavailable" : "unavailable: \(reason)"
        }
    }

    /// One string for tables and rows: "≈ 14 W", "6.1 GB", "—".
    var inline: String {
        switch state {
        case .measured: return unit.isEmpty ? text : (unit == "%" || unit == "°" ? text + unit : "\(text) \(unit)")
        case .estimated: return "≈ " + (unit.isEmpty ? text : (unit == "%" ? text + unit : "\(text) \(unit)"))
        case .unavailable: return "—"
        }
    }
}

/// A number with a smaller unit beside it, in one of the three states:
/// measured in the primary colour, estimated with a leading "≈" in the second
/// colour, unavailable as a dash in the third colour with the reason on hover.
struct ValueText: View {
    var shown: Shown
    var font: Font = Tokens.Typography.big
    var size: CGFloat = 30
    var tracking: CGFloat = Tokens.Typography.bigTracking
    var color: Color? = nil

    var body: some View {
        let main: Color = {
            switch shown.state {
            case .measured: return color ?? Tokens.Palette.text1
            case .estimated: return Tokens.Palette.text2
            case .unavailable: return Tokens.Palette.text3
            }
        }()
        HStack(alignment: .firstTextBaseline, spacing: 1) {
            if shown.state == .estimated {
                Text("≈ ").font(font).foregroundStyle(Tokens.Palette.text2)
            }
            Text(shown.text)
                .font(font).tracking(tracking).monospacedDigit()
                .foregroundStyle(main)
                .contentTransition(.opacity)
            if !shown.unit.isEmpty, !isUnavailable {
                Text(shown.unit)
                    .font(.system(size: size * Tokens.Typography.unitScale, weight: .semibold))
                    .foregroundStyle(Tokens.Palette.text2)
            }
        }
        .lineLimit(1)
        .fixedSize()
        // A figure and its unit read as one token ("78%", "2.8 KB/s") in every layout
        // direction: right to left they must not swap.
        .environment(\.layoutDirection, .leftToRight)
        .fontDesign(Look.current.fontDesign)
        .help(reason ?? "")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(shown.spoken())
    }

    private var isUnavailable: Bool { if case .unavailable = shown.state { true } else { false } }
    private var reason: String? { if case .unavailable(let r) = shown.state { r } else { nil } }
}

extension ValueText {
    static func mid(_ shown: Shown, color: Color? = nil) -> ValueText {
        ValueText(shown: shown, font: Tokens.Typography.mid, size: 20, tracking: Tokens.Typography.midTracking, color: color)
    }
    static func hero(_ shown: Shown, color: Color? = nil) -> ValueText {
        ValueText(shown: shown, font: Tokens.Typography.hero, size: 40, tracking: -1, color: color)
    }
}

/// Body-size text for a reading in a row or table cell.
struct InlineValue: View {
    var shown: Shown
    var color: Color = Tokens.Palette.text1

    var body: some View {
        let tint: Color = {
            switch shown.state {
            case .measured: return color
            case .estimated: return Tokens.Palette.text2
            case .unavailable: return Tokens.Palette.text3
            }
        }()
        Text(shown.inline)
            .monospacedDigit()
            .fontDesign(Look.current.fontDesign)
            .foregroundStyle(tint)
            .contentTransition(.opacity)
            .help({ if case .unavailable(let r) = shown.state { return r } else { return "" } }())
            .accessibilityLabel(shown.spoken())
    }
}

// MARK: Surfaces

struct CardBackground: ViewModifier {
    var radius: CGFloat = Tokens.Radius.md
    var fill: Color = Tokens.Palette.card

    func body(content: Content) -> some View {
        content
            .background(fill, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Tokens.Palette.line, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

extension View {
    func card(radius: CGFloat = Tokens.Radius.md) -> some View { modifier(CardBackground(radius: radius)) }

    /// The `.cap` label style: 11 pt semibold, uppercase, wide tracking, third text colour.
    func capStyle() -> some View {
        self.font(Tokens.Typography.caption)
            .tracking(Tokens.Typography.captionTracking)
            .textCase(.uppercase)
            .foregroundStyle(Tokens.Palette.text3)
    }

    /// Lifts on hover, as `.lift` does in the design.
    func lift() -> some View { modifier(LiftModifier()) }
}

private struct LiftModifier: ViewModifier {
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .background(hovering ? Tokens.Palette.card2 : .clear)
            .offset(y: hovering && !reduceMotion ? -2 : 0)
            .animation(reduceMotion ? nil : Tokens.Motion.hover, value: hovering)
            .onHover { hovering = $0 }
    }
}

struct Hairline: View {
    var body: some View { Rectangle().fill(Tokens.Palette.line).frame(height: 1) }
}

// MARK: Data atoms

/// A thin usage bar whose width eases to its new value.
struct UsageBar: View {
    var fraction: Double
    var color: Color
    var height: CGFloat = 4

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Tokens.Palette.card2)
                Capsule().fill(LinearGradient(colors: [color.opacity(0.55), color], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(0, min(1, fraction.isFinite ? fraction : 0)) * proxy.size.width)
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

struct Chip: View {
    enum Style { case plain, ok, warn, crit, accent, outline }
    var text: String
    var style: Style = .plain
    var live = false
    var height: CGFloat = 20

    var body: some View {
        HStack(spacing: 5) {
            if live { PulseDot(color: foreground) }
            Text(text).font(Tokens.Typography.chip).lineLimit(1)
        }
        .foregroundStyle(foreground)
        .padding(.horizontal, 8)
        .frame(height: height)
        .background(background, in: Capsule())
        .overlay(Capsule().strokeBorder(style == .outline ? Tokens.Palette.line2 : .clear, lineWidth: 1))
        .fixedSize()
    }

    private var foreground: Color {
        switch style {
        case .plain, .outline: Tokens.Palette.text2
        case .ok: Tokens.Palette.ok
        case .warn: Tokens.Palette.warn
        case .crit: Tokens.Palette.crit
        case .accent: Tokens.Palette.accentText
        }
    }

    private var background: Color {
        switch style {
        case .plain: Tokens.Palette.card2
        case .outline: .clear
        case .ok: Tokens.Palette.ok.opacity(0.15)
        case .warn: Tokens.Palette.warn.opacity(0.16)
        case .crit: Tokens.Palette.crit.opacity(0.16)
        case .accent: Tokens.Palette.accent.opacity(0.16)
        }
    }
}

/// A 7 pt state dot with a soft halo. The design pulses it every 1.8 s, but a looping
/// SwiftUI animation re-renders the whole panel on every display frame: with one dot in
/// the overview header the panel cost 14% of a core instead of about 2% (measured
/// 2026-11-29, docs/overhead.md). The budget wins, so the dot is still.
struct PulseDot: View {
    var color: Color

    var body: some View {
        Circle().fill(color).frame(width: 7, height: 7)
            .background(Circle().fill(color.opacity(0.22)).frame(width: 13, height: 13))
            .frame(width: 7, height: 7)
            .accessibilityHidden(true)
    }
}

/// The two-letter square beside an owner's name.
struct Tile: View {
    var mark: String
    var size: CGFloat = 26

    var body: some View {
        Text(mark)
            .font(Tokens.Typography.tile)
            .foregroundStyle(Tokens.Palette.text1)
            .frame(width: size, height: size)
            .background(Tokens.Palette.card2, in: RoundedRectangle(cornerRadius: Tokens.Radius.tile, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Tokens.Radius.tile, style: .continuous).strokeBorder(Tokens.Palette.line, lineWidth: 1))
            .accessibilityHidden(true)
    }
}

/// A row of pill buttons where one is selected (`.seg`).
struct Segmented<Value: Hashable>: View {
    var options: [(value: Value, label: String, enabled: Bool)]
    @Binding var selection: Value
    var label: String

    var body: some View {
        HStack(spacing: 1) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                let on = option.value == selection
                Button {
                    selection = option.value
                } label: {
                    Text(option.label)
                        .font(Tokens.Typography.bodyMedium)
                        .lineLimit(1)
                        .fixedSize()
                        .foregroundStyle(on ? Tokens.Palette.text1 : (option.enabled ? Tokens.Palette.text2 : Tokens.Palette.text3))
                        .padding(.horizontal, 12)
                        .frame(height: 24)
                        .background(on ? Tokens.Palette.card2 : .clear, in: Capsule())
                        .overlay(Capsule().strokeBorder(on ? Tokens.Palette.line2 : .clear, lineWidth: 1))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(!option.enabled)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Tokens.Palette.card, in: Capsule())
        .overlay(Capsule().strokeBorder(Tokens.Palette.line, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}

/// A small round icon button (`.btn.ghost.icon`).
struct IconButton: View {
    var symbol: String
    var label: String
    var action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(hovering ? Tokens.Palette.text1 : Tokens.Palette.text2)
                .frame(width: 28, height: 28)
                .background(hovering ? Tokens.Palette.card2 : .clear, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(label)
        .help(label)
    }
}

extension Format.Quantity {
    /// The panels' one rule for amounts and rates: one decimal under 10, kept when it is ".0"
    /// ("2.0 GB" beside "2.7 GB", "1.0 MB/s"), whole numbers from 10 ("13 GB", "24 MB/s").
    /// Whole units (MB, KB, B) and figures already whole stay as they are.
    var panel: Format.Quantity {
        guard ["GB", "TB", "MB/s", "GB/s", "KB/s"].contains(unit), let v = Double(value) else { return self }
        if v >= 9.95 { return Format.Quantity(value: String(Int(v.rounded())), unit: unit) }
        return Format.Quantity(value: String(format: "%.1f", v), unit: unit)
    }
}
