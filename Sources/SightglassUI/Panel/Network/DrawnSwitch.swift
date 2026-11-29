import SwiftUI

/// A small on/off switch drawn with shapes, so the image renderer draws it too (it cannot draw
/// AppKit's switch). Click to flip; spoken as a switch.
struct DrawnSwitch: View {
    @Binding var isOn: Bool
    var label: String

    var body: some View {
        Button { isOn.toggle() } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule().fill(isOn ? Tokens.Palette.accent : Tokens.Palette.card2)
                    .overlay(Capsule().strokeBorder(Tokens.Palette.line2, lineWidth: isOn ? 0 : 1))
                Circle().fill(Color.white).shadow(color: .black.opacity(0.25), radius: 1, y: 0.5).padding(2)
            }
            .frame(width: 30, height: 17)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityAddTraits(.isButton)
    }
}

/// Round trips as a thin line of fixed height, newest at the right; gaps where a probe was lost.
struct LatencyLine: View {
    var values: [Double?]
    var slots = 30
    var color: Color = Tokens.Palette.network

    var body: some View {
        Canvas { context, size in
            let recent = Array(values.suffix(slots))
            let peak = max(recent.compactMap { $0 }.max() ?? 0, 0.001) * 1.15
            let step = size.width / CGFloat(max(slots - 1, 1))
            let offset = CGFloat(slots - recent.count) * step
            var path = Path()
            var drawing = false
            for (i, v) in recent.enumerated() {
                guard let v else { drawing = false; continue }
                let p = CGPoint(x: offset + CGFloat(i) * step, y: size.height - CGFloat(v / peak) * size.height)
                if drawing { path.addLine(to: p) } else { path.move(to: p); drawing = true }
            }
            context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
        }
        .accessibilityHidden(true)
    }
}
