import SightglassEngine
import SightglassHistory
import SightglassInsights
import SwiftUI

// Disk and Power in detail (DESIGN 8.2): larger versions of the panel content, with tables and
// history. Their graphs follow the toolbar's range.

/// One row of a volumes table, every size in Finder's decimal units.
struct VolumeRow: Equatable, Identifiable {
    var id: String
    var name: String
    var capacity: String
    var used: String
    var free: String
    var purgeable: Shown
    var usedFraction: Double
    var boot: Bool

    static func rows(_ volumes: [VolumeSpace]) -> [VolumeRow] {
        volumes.sorted { $0.isBoot != $1.isBoot ? $0.isBoot : $0.name < $1.name }.map { v in
            let used = v.totalBytes >= v.availableBytes ? v.totalBytes - v.availableBytes : 0
            return VolumeRow(id: v.mountPoint, name: v.name, capacity: Format.diskBytes(v.totalBytes).text,
                             used: Format.diskBytes(used).text, free: Format.diskBytes(v.shownFreeBytes).text,
                             purgeable: Shown.from(v.purgeableBytes) { Format.diskBytes($0).text },
                             usedFraction: v.totalBytes > 0 ? Double(used) / Double(v.totalBytes) : 0, boot: v.isBoot)
        }
    }
}

/// A key and value row of a facts card.
private struct FactRow: View {
    var key: String
    var value: Shown
    var body: some View {
        HStack {
            Text(key).foregroundStyle(Tokens.Palette.text2)
            Spacer()
            InlineValue(shown: value)
        }
        .font(Tokens.Typography.body)
        .padding(.horizontal, 16).padding(.vertical, 9)
        .overlay(alignment: .top) { Hairline() }
    }
}

/// A titled card in a detail view.
private struct DetailCard<Content: View>: View {
    var title: String
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(Tokens.Typography.h3).padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 8)
                .accessibilityAddTraits(.isHeader)
            content
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .card()
    }
}

struct DiskDetailView: View {
    var model: AppModel
    @Binding var range: GraphRange
    @State private var recorded = RecordedSeries()

    var body: some View {
        let s = model.snapshot
        let d = s?.disk
        VStack(alignment: .leading, spacing: 18) {
            DetailCard(title: String(localized: "Reading and writing")) {
                HStack(spacing: 24) {
                    figure(String(localized: "Read"), .rate(d?.readBytesPerSecond ?? .unavailable(String(localized: "Not read yet"))), Tokens.Palette.disk)
                    figure(String(localized: "Write"), .rate(d?.writeBytesPerSecond ?? .unavailable(String(localized: "Not read yet"))), Tokens.Palette.text2)
                    Spacer()
                }
                .padding(.horizontal, 16).padding(.bottom, 8)
                let rec = range.isRecorded
                MirroredGraph(down: range.slice(rec ? recorded.values(.diskRead) : model.history.diskRead),
                              up: range.slice(rec ? recorded.values(.diskWrite) : model.history.diskWrite), slots: range.slots,
                              times: range.sliceTimes(rec ? recorded.times : model.history.times), downColor: Tokens.Palette.disk, floor: 100_000)
                    .frame(height: 150)
                    .overlay { RecordedNote(series: recorded, range: range) }
                    .accessibilityElement()
                    .accessibilityLabel("Disk reads and writes over \(range.spokenSpan)")
            }
            HStack(alignment: .top, spacing: 16) {
                DetailCard(title: String(localized: "Volumes")) {
                    let rows = VolumeRow.rows(d?.volumes ?? [])
                    if rows.isEmpty { QuietNote(text: String(localized: "Reading volume space…")).padding(16) }
                    ForEach(rows) { row in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(row.name).font(Tokens.Typography.bodyMedium).lineLimit(1).truncationMode(.middle)
                                if row.boot { Chip(text: String(localized: "Startup"), style: .outline) }
                                Spacer()
                                Text("\(row.free) free of \(row.capacity)").font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2)
                            }
                            UsageBar(fraction: row.usedFraction, color: Tokens.Palette.disk)
                            HStack {
                                Text("Used \(row.used)")
                                Spacer()
                                Text("Purgeable \(row.purgeable.inline)")
                            }
                            .font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3)
                        }
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .overlay(alignment: .top) { Hairline() }
                    }
                }
                .frame(minWidth: 340)
                VStack(spacing: 16) {
                    PanelFindings(model: model, rules: PanelFindings.disk)
                    DetailCard(title: String(localized: "Who reads and writes")) {
                        OwnersTable(owners: Array(model.diskOwners.prefix(12)), columns: [.disk, .cpu, .memory],
                                    barColor: Tokens.Palette.disk, cores: s?.machine.coreCount ?? 1, scale: model.settings.cpuScale)
                    }
                }
                .frame(minWidth: 420)
            }
        }
        .onChange(of: range, initial: true) { _, new in recorded.load([.diskRead, .diskWrite], range: new, store: model.historyStore) }
        .onDisappear { recorded.clear() }
    }

    private func figure(_ title: String, _ shown: Shown, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).capStyle()
            ValueText.mid(shown, color: color)
        }
    }
}

struct PowerDetailView: View {
    var model: AppModel
    @Binding var range: GraphRange
    @State private var recorded = RecordedSeries()

    var body: some View {
        let s = model.snapshot
        let b = s?.battery
        let t = s?.thermal
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top, spacing: 16) {
                graphCard(String(localized: "System power"), .watts(b?.systemPowerWatts ?? .unavailable(String(localized: "Not read yet"))),
                          values: range.isRecorded ? recorded.values(.systemEnergy) : model.history.systemPowerWatts, color: Tokens.Palette.power)
                graphCard(String(localized: "CPU temperature"), .celsius(t?.cpuTemperatureCelsius ?? .unavailable(String(localized: "Not read yet"))),
                          values: range.isRecorded ? recorded.values(.cpuTemperature) : model.history.cpuTemperature, color: Tokens.Palette.temperature)
            }
            HStack(alignment: .top, spacing: 16) {
                DetailCard(title: String(localized: "Battery")) {
                    if let b, b.isPresent {
                        FactRow(key: String(localized: "Charge"), value: .percent(b.chargeFraction))
                        FactRow(key: String(localized: "Power source"), value: Shown.from(b.isOnACPower) { $0 ? String(localized: "Power adapter") : String(localized: "Battery") })
                        // On the adapter and full there is no time to show: the row is left out, not dashed.
                        let time = b.isCharging.value == true ? b.timeToFullSeconds : b.timeRemainingSeconds
                        if time.isAvailable || b.isOnACPower.value != true {
                            FactRow(key: b.isCharging.value == true ? String(localized: "Time to full") : String(localized: "Time remaining"),
                                    value: Shown.from(time) { Format.duration(seconds: $0) })
                        }
                        FactRow(key: String(localized: "Health"), value: .percent(b.healthFraction))
                        FactRow(key: String(localized: "Cycles"), value: Shown.from(b.cycleCount) { Format.grouped($0) })
                        FactRow(key: String(localized: "Adapter"), value: Shown.from(b.adapterWatts, unit: "W") { Format.fixed($0, decimals: 0) })
                    } else {
                        QuietNote(text: String(localized: "This Mac has no battery.")).padding(16)
                    }
                }
                DetailCard(title: String(localized: "Heat")) {
                    FactRow(key: String(localized: "Thermal state"), value: Shown.from(t?.pressure ?? .unavailable(String(localized: "Not read yet"))) { $0.rawValue.capitalized })
                    FactRow(key: String(localized: "Fans"), value: Shown.from(t?.fans ?? .unavailable(String(localized: "Not read yet"))) { fans in
                        fans.isEmpty ? String(localized: "None") : fans.map { Format.grouped(Int($0.rpm.rounded())) }.joined(separator: " · ") + " rpm"
                    })
                    ForEach((t?.sensors ?? []).sorted { $0.celsius > $1.celsius }.prefix(8)) { sensor in
                        FactRow(key: sensor.name, value: Shown(text: Format.fixed(sensor.celsius, decimals: 0), unit: "°C"))
                    }
                }
            }
            DetailCard(title: String(localized: "Who uses the energy")) {
                OwnersTable(owners: Array(model.energyOwners.prefix(12)), columns: [.energy, .cpu, .memory], barColor: Tokens.Palette.power,
                            cores: s?.machine.coreCount ?? 1, scale: model.settings.cpuScale, remainder: s?.attribution?.remainder)
                BatteryImpactEntry(model: model).padding(.horizontal, 16).padding(.bottom, 12)
            }
        }
        .onChange(of: range, initial: true) { _, new in recorded.load([.systemEnergy, .cpuTemperature], range: new, store: model.historyStore) }
        .onDisappear { recorded.clear() }
    }

    private func graphCard(_ title: String, _ now: Shown, values: [Double?], color: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(Tokens.Typography.h3)
                Spacer()
                ValueText.mid(now, color: color)
            }
            Sparkline(values: range.slice(values), color: color, ceiling: nil, slots: range.slots, lineWidth: 1.6, showsNewest: range == .live)
                .frame(height: 110)
                .overlay { RecordedNote(series: recorded, range: range) }
                .accessibilityElement()
                .accessibilityLabel("\(title) over \(range.spokenSpan)")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .card()
    }
}
