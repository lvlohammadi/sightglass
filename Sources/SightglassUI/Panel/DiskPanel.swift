import SightglassEngine
import SwiftUI

/// Disk: `design/PanelDisk.dc.html`.
struct DiskPanel: View {
    var model: AppModel
    var coordinator: PanelCoordinator
    @State private var range: GraphRange = .live

    var body: some View {
        let s = model.snapshot
        let d = s?.disk
        PanelFrame(module: .disk, subtitle: subtitle(d), coordinator: coordinator) {
            ForEach(d?.volumes ?? []) { volume in VolumeCard(volume: volume) }
            if d?.volumes.isEmpty ?? true { QuietNote(text: "Reading volume space…") }

            VStack(alignment: .leading, spacing: 6) {
                SectionTitle(title: "Activity") {
                    HStack(spacing: 4) {
                        Text("Read \(Shown.rate(d?.readBytesPerSecond ?? .unavailable("")).inline)").foregroundStyle(Tokens.Palette.disk)
                        Text("· Write \(Shown.rate(d?.writeBytesPerSecond ?? .unavailable("")).inline)").foregroundStyle(Tokens.Palette.text2)
                    }
                    .font(Tokens.Typography.small).monospacedDigit()
                }
                MirroredActivity(read: range.slice(model.history.diskRead), write: range.slice(model.history.diskWrite), slots: range.slots)
                    .frame(height: 64)
                    .background(Tokens.Palette.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .accessibilityElement()
                    .accessibilityLabel("Disk reads and writes over \(range.spokenSpan)")
            }

            VStack(alignment: .leading, spacing: 2) {
                SectionTitle(title: "Reading and writing") {
                    Button("All ›") { coordinator.openInWindow(.disk) }
                        .buttonStyle(.plain).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2)
                }
                let rows = model.diskOwners.filter { total($0) > 0 }.prefix(4)
                if rows.isEmpty {
                    QuietNote(text: model.diskOwners.isEmpty ? "Measuring who is reading and writing…" : "No app is reading or writing right now.")
                } else {
                    let top = max(rows.map(total).max() ?? 1, 1)
                    ForEach(Array(rows)) { o in
                        OwnerRow(owner: o, value: Shown.rate(.measured(total(o))), detail: ownerDetail(o),
                                 fraction: total(o) / top, color: Tokens.Palette.disk)
                    }
                }
            }
        } footer: {
            HStack {
                RangeControl(range: $range)
                Spacer()
                if let ssd = s?.thermal.sensors.first(where: { $0.name == "SSD" }) {
                    Text("SSD temperature \(Int(ssd.celsius.rounded())) °C").font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2)
                }
            }
        }
    }

    private func total(_ o: OwnerUsage) -> Double {
        (o.diskReadBytesPerSecond.value ?? 0) + (o.diskWriteBytesPerSecond.value ?? 0)
    }

    private func subtitle(_ d: DiskVitals?) -> String {
        guard let d, !d.volumes.isEmpty else { return "" }
        let count = d.volumes.count == 1 ? "1 volume" : "\(d.volumes.count) volumes"
        return d.bootVolume.map { "\(count) · startup disk \(Format.diskBytes($0.totalBytes).text)" } ?? count
    }
}

struct VolumeCard: View {
    var volume: VolumeSpace

    var body: some View {
        let total = Double(max(volume.totalBytes, 1))
        let purgeable = Double(volume.purgeableBytes.value ?? 0)
        let free = Double(volume.availableBytes) - purgeable
        let used = max(0, total - Double(volume.availableBytes))
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(volume.name).font(Tokens.Typography.h3)
                if !volume.isBoot { Chip(text: "external", style: .outline, height: 18) }
                Spacer()
                Text(Format.diskBytes(volume.availableBytes).text).font(Tokens.Typography.h3).monospacedDigit()
                Text("free of \(Format.diskBytes(volume.totalBytes).text)").font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2)
            }
            GeometryReader { proxy in
                HStack(spacing: 2) {
                    Capsule().fill(Tokens.Palette.disk).frame(width: proxy.size.width * used / total)
                    Capsule().fill(Tokens.Palette.disk.opacity(0.4)).frame(width: proxy.size.width * purgeable / total)
                    Capsule().fill(Tokens.Palette.card2).frame(width: max(0, proxy.size.width * free / total - 4))
                }
            }
            .frame(height: 8)
            HStack(spacing: 12) {
                legend("Used \(Format.diskBytes(UInt64(used)).text)", Tokens.Palette.disk)
                if volume.purgeableBytes.isAvailable { legend("Purgeable \(Format.diskBytes(UInt64(purgeable)).text)", Tokens.Palette.disk.opacity(0.4)) }
            }
        }
        .padding(.vertical, 10).padding(.horizontal, 12)
        .card(radius: 12)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(volume.name): \(Format.diskBytes(volume.availableBytes).text) free of \(Format.diskBytes(volume.totalBytes).text)"
                            + (volume.purgeableBytes.isAvailable ? ", including \(Format.diskBytes(UInt64(purgeable)).text) the system can purge" : ""))
    }

    private func legend(_ text: String, _ color: Color) -> some View {
        HStack(spacing: 5) { Circle().fill(color).frame(width: 7, height: 7); Text(text) }
            .font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2)
    }
}

/// Reads above the line, writes below, on a shared scale.
struct MirroredActivity: View {
    var read: [Double?]
    var write: [Double?]
    var slots: Int

    var body: some View {
        let peak = max((read + write).compactMap { $0 }.max() ?? 1, 100_000)
        GeometryReader { proxy in
            VStack(spacing: 0) {
                Sparkline(values: read, color: Tokens.Palette.disk, ceiling: peak * 1.1, slots: slots, fillOpacity: 0.18)
                    .frame(height: proxy.size.height / 2)
                Sparkline(values: write, color: Tokens.Palette.text2, ceiling: peak * 1.1, slots: slots, fillOpacity: 0.12)
                    .frame(height: proxy.size.height / 2)
                    .scaleEffect(x: 1, y: -1)
            }
        }
    }
}
