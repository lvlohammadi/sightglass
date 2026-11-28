import SightglassEngine
import SwiftUI

/// Power and heat: `design/PanelPower.dc.html`. Fan speed is shown, never changed.
struct PowerPanel: View {
    var model: AppModel
    var coordinator: PanelCoordinator
    @State private var range: GraphRange = .live

    var body: some View {
        let s = model.snapshot
        let b = s?.battery
        let t = s?.thermal
        PanelFrame(module: .power, subtitle: subtitle(b, t), coordinator: coordinator) {
            if b?.isPresent ?? false { battery(b!) }

            VStack(alignment: .leading, spacing: 6) {
                SectionTitle(title: "System power") {
                    InlineValue(shown: .watts(b?.systemPowerWatts ?? .unavailable("")), color: Tokens.Palette.power)
                        .font(Tokens.Typography.h3)
                }
                PanelGraph(values: model.history.systemPowerWatts, color: Tokens.Palette.power, range: range, ceiling: nil, height: 60,
                           label: "System power over \(range.spokenSpan)")
                KeyValueCard {
                    KeyValueRow(key: "CPU power", value: .dash("macOS 27 does not report CPU power to apps on this chip"))
                    KeyValueRow(key: "GPU power", value: .dash("Not read yet: the GPU energy counter works on this chip but is not wired in"))
                    KeyValueRow(key: "Memory power", value: .dash("macOS 27 does not report memory power to apps on this chip"))
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                SectionTitle(title: "Temperatures") {
                    Text(fanText(t)).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2).monospacedDigit()
                        .help("Fan speed is read only; Sightglass never changes it.")
                }
                let sensors = t?.sensors ?? []
                if sensors.isEmpty {
                    QuietNote(text: t?.cpuTemperatureCelsius.reason ?? "Reading the sensors…")
                } else {
                    ForEach(sensors) { sensor in
                        HStack(spacing: 10) {
                            Text(sensor.name).frame(width: 130, alignment: .leading).lineLimit(1)
                            // DESIGN.md 7.7: at or above 60 °C a reading takes the power hue.
                            UsageBar(fraction: (sensor.celsius - 20) / 80, color: sensor.celsius >= 60 ? Tokens.Palette.power : Tokens.Palette.temperature)
                            Text((t?.cpuTemperatureCelsius.isEstimated ?? false ? "≈ " : "") + "\(Int(sensor.celsius.rounded())) °C")
                                .frame(width: 52, alignment: .trailing).monospacedDigit()
                        }
                        .font(.system(size: 12))
                        .padding(.horizontal, 4)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(sensor.name) \(Int(sensor.celsius.rounded())) degrees")
                    }
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                SectionTitle(title: "Using energy") {
                    Button("All ›") { coordinator.openInWindow(.power) }
                        .buttonStyle(.plain).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2)
                }
                let rows = Array(model.energyOwners.prefix(4))
                if rows.isEmpty {
                    QuietNote(text: "Measuring energy per app…")
                } else {
                    let top = max(rows.compactMap(\.energyWatts.value).max() ?? 1, 0.5)
                    let sum = rows.compactMap(\.energyWatts.value).reduce(0, +)
                    ForEach(rows) { o in
                        OwnerRow(owner: o, value: .watts(o.energyWatts), detail: ownerDetail(o),
                                 fraction: (o.energyWatts.value ?? 0) / top, color: Tokens.Palette.power,
                                 trailingNote: share(o, of: b?.systemPowerWatts.value ?? sum))
                            .help("CPU energy of this owner's processes")
                    }
                    if let r = model.snapshot?.attribution?.remainder {
                        RemainderRow(title: "Rest of the system", value: .watts(r.energyWatts),
                                     fraction: min(1, (r.energyWatts.value ?? 0) / max(top, 0.001)), color: Tokens.Palette.power,
                                     help: "System power that no row above accounts for: display, GPU, memory, and processes Sightglass cannot read.")
                    }
                }
            }
        } footer: {
            HStack {
                RangeControl(range: $range)
                Spacer()
                Text(t?.lowPowerMode ?? false ? "Low Power Mode on" : "Low Power Mode off")
                    .font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2)
            }
        }
    }

    /// "Not connected" only when the battery said so; any other missing reading is a dash.
    private func adapterText(_ b: BatteryVitals) -> Shown {
        if let watts = b.adapterWatts.value { return Shown(text: "\(Int(watts.rounded())) W") }
        if b.isOnACPower.value == false { return Shown(text: "Not connected") }
        return .dash(b.adapterWatts.reason ?? "")
    }

    private func share(_ o: OwnerUsage, of total: Double) -> (String, Chip.Style)? {
        guard let w = o.energyWatts.value, total > 0 else { return nil }
        return ("\(Format.percent(w / total))%", .plain)
    }

    private func subtitle(_ b: BatteryVitals?, _ t: ThermalVitals?) -> String {
        var parts: [String] = []
        if let b, b.isPresent { parts.append(b.isOnACPower.value == true ? "On power adapter" : "On battery") }
        if let p = t?.pressure.value { parts.append("thermal state \(p.rawValue)") }
        return parts.joined(separator: " · ")
    }

    private func fanText(_ t: ThermalVitals?) -> String {
        switch t?.fans {
        case .measured(let fans), .estimated(let fans):
            return fans.isEmpty ? "No fans" : "Fans " + fans.map { Format.grouped(Int($0.rpm.rounded())) }.joined(separator: " · ") + " rpm"
        default:
            return "Fans —"
        }
    }

    private func battery(_ b: BatteryVitals) -> some View {
        let charge = b.chargeFraction.value
        return HStack(spacing: 14) {
            ZStack {
                Circle().stroke(Tokens.Palette.card2, lineWidth: 6)
                if let charge {
                    Circle().trim(from: 0, to: charge)
                        .stroke(charge < 0.2 ? Tokens.Palette.warn : Tokens.Palette.ok, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                Text(Shown.percent(b.chargeFraction).inline).font(.system(size: 14, weight: .bold)).monospacedDigit()
            }
            .frame(width: 58, height: 58)
            .accessibilityElement()
            .accessibilityLabel("Battery \(Shown.percent(b.chargeFraction).spoken())")
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    if let left = b.timeRemainingSeconds.value {
                        Text("≈ " + Format.duration(seconds: left)).font(Tokens.Typography.mid)
                        Text("remaining at this rate").font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2)
                    } else if let full = b.timeToFullSeconds.value {
                        Text("≈ " + Format.duration(seconds: full)).font(Tokens.Typography.mid)
                        Text("until full").font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2)
                    } else {
                        Text(b.isCharging.value == true ? "Charging" : (b.isOnACPower.value == true ? "Charged · on AC" : "On battery"))
                            .font(Tokens.Typography.h3)
                    }
                }
                KeyValueRow(key: "Health · cycles",
                            value: Shown(text: "\(Shown.percent(b.healthFraction).inline) · \(b.cycleCount.value.map(String.init) ?? "—")"))
                KeyValueRow(key: "Adapter",
                            value: adapterText(b))
                    .help(b.adapterName ?? "")
            }
        }
        .padding(12)
        .card(radius: 12)
    }
}
