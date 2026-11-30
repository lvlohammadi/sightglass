import SightglassEngine
import SwiftUI

/// The gallery's sheet of drawn symbols, glyph states and gauges at their real sizes, so
/// stroke weights and alignment can be compared side by side.
struct SymbolSheet: View {
    var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Symbols").capStyle()
            // Glyph states, then drawn symbols: two rows, so no caption has to wrap.
            HStack(spacing: 22) {
                ForEach([Health.calm, .notice, .critical, .paused], id: \.self) { health in
                    VStack(spacing: 6) {
                        GlyphView(health: health, size: 24)
                        caption(String(describing: health))
                    }
                }
            }
            HStack(spacing: 22) {
                ForEach(DrawnSymbol.allCases, id: \.self) { symbol in
                    VStack(spacing: 6) {
                        DrawnSymbolView(symbol: symbol, size: 24, color: Tokens.Palette.text1)
                        caption(symbol.title)
                    }
                }
            }
            HStack(spacing: 10) {
                ForEach(DrawnSymbol.allCases, id: \.self) { symbol in
                    DrawnSymbolView(symbol: symbol, size: 14)
                        .frame(width: 26, height: 26)
                        .background(Tokens.Palette.card2, in: RoundedRectangle(cornerRadius: Tokens.Radius.tile, style: .continuous))
                }
                ForEach(["cpu", "memorychip", "internaldrive", "network", "bolt"], id: \.self) { name in
                    SymbolTile(symbol: name)
                }
            }
            Text("Gauges").capStyle()
            HStack(spacing: 16) {
                ForEach([0.0, 0.23, 0.71, 1.0], id: \.self) { v in
                    ArcGauge(value: v, peak: min(v + 0.15, 1), color: Tokens.Palette.cpu, lineWidth: 6) {
                        Text("\(Int(v * 100))").font(Tokens.Typography.figure(15)).monospacedDigit()
                    }
                    .frame(width: 60, height: 60)
                }
                ArcGauge(value: nil, color: Tokens.Palette.cpu, lineWidth: 6) { Text("—").foregroundStyle(Tokens.Palette.text3) }
                    .frame(width: 60, height: 60)
                RingGauge(value: 0.64, color: Tokens.Palette.ok, lineWidth: 6, band: 0.5) { Image(systemName: "bolt.fill").font(.system(size: 11)) }
                    .frame(width: 60, height: 60)
            }
            Text("Tanks and strips").capStyle()
            VStack(spacing: 10) {
                GlassTank(used: 0.82, purgeable: 0.06, color: Tokens.Palette.disk, tilt: 0.7)
                GlassTank(used: 0.31, purgeable: 0.2, color: Tokens.Palette.disk, tilt: -0.7)
                ForEach([28.0, 47, 61, 88], id: \.self) { c in HeatStrip(celsius: c) }
                HeatStrip(celsius: nil)
            }
            .frame(width: 360)
        }
        .padding(16)
        .frame(width: 540, alignment: .leading)
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3).lineLimit(1).fixedSize()
    }
}
