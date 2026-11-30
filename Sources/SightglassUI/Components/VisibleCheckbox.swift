import SwiftUI

/// A checkbox whose unchecked box always shows its border. macOS 27's own unchecked checkbox
/// is a pale fill with no border in light mode, which reads as disabled on the Settings and
/// first-run backgrounds. Same size, place and keyboard behaviour as the native one; checked
/// uses the accent colour as the system does.
struct VisibleCheckboxStyle: ToggleStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                ZStack {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(configuration.isOn ? Color.accentColor : Tokens.Palette.surface)
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(configuration.isOn ? Color.clear : Tokens.Palette.text3, lineWidth: 1)
                    if configuration.isOn {
                        Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                    }
                }
                .frame(width: 14, height: 14)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 2 }
                configuration.label
            }
            .contentShape(Rectangle())
            .opacity(isEnabled ? 1 : 0.45)
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

extension ToggleStyle where Self == VisibleCheckboxStyle {
    /// A checkbox with a visible border when unchecked (see `VisibleCheckboxStyle`).
    static var visibleCheckbox: VisibleCheckboxStyle { VisibleCheckboxStyle() }
}
