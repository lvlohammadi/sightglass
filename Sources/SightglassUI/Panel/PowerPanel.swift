import SightglassEngine
import SightglassHistory
import SwiftUI

/// Power and heat: `design/PanelPower.dc.html`. Fan speed is shown, never changed.
struct PowerPanel: View {
    var model: AppModel
    var coordinator: PanelCoordinator
    @State private var range: GraphRange = .live
    @State private var recorded = RecordedSeries()
    @State private var recordedOwners = RecordedOwners()
    @State private var listMode: OwnerListMode = .apps
    @State private var expanded: Set<OwnerID> = []
    @State private var graphPlayhead = GraphPlayhead()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let s = model.snapshot
        let b = s?.battery
        let t = s?.thermal
        PanelFrame(module: .power, subtitle: subtitle(b, t), coordinator: coordinator,
                   condition: model.condition(for: .power), retry: { model.retry() }) {
            let sec_battery = Group {
                if b?.isPresent ?? false { battery(b!) }
            }
            let sec_graph = Group {
                VStack(alignment: .leading, spacing: 6) {
                    SectionTitle(title: String(localized: "System power")) {
                        InlineValue(shown: .watts(b?.systemPowerWatts ?? .unavailable("")), color: Tokens.Palette.power)
                            .font(Tokens.Typography.h3)
                    }
                    PanelGraph(values: range.isRecorded ? recorded.values(.systemEnergy) : model.history.systemPowerWatts,
                               color: Tokens.Palette.power, range: range, ceiling: nil, height: 60,
                               label: String(localized: "System power over \(range.spokenSpan)"), times: range.isRecorded ? recorded.times : model.history.times,
                               format: { Format.power($0).text }, playhead: graphPlayhead,
                               stack: range.isRecorded ? recordedOwners.window.map { OwnerStack(window: $0) } : nil,
                               extras: range.isRecorded ? recorded.extras(.systemEnergy) : nil)
                        .overlay { RecordedNote(series: recorded, range: range) }
                    if let window = range == .hour ? model.ownerWindow : (range.isRecorded ? recordedOwners.window : nil) {
                        ActivityStrips(window: window, color: Tokens.Palette.power, playhead: graphPlayhead.time.map { window.bucket(at: $0) })
                            .padding(.horizontal, 6)
                    }
                    PlayheadBar(playhead: graphPlayhead, model: model)
                    // Only what this Mac measures: CPU and memory power are not reported to apps
                    // on macOS 27, so they get no row at all, and GPU power only once it is read.
                    if let gpu = s?.gpu.powerWatts, gpu.value != nil {
                        KeyValueCard {
                            KeyValueRow(key: String(localized: "GPU power"), value: .watts(gpu))
                        }
                    }
                }
            }
            // A Mac whose sensors cannot be read gets no temperature section, not an empty one.
            let sensorsUnreadable = (t?.sensors.isEmpty ?? false) && t?.cpuTemperatureCelsius.value == nil
                && t?.cpuTemperatureCelsius.reason?.isEmpty == false
            let sec_temperatures = Group {
                if !sensorsUnreadable {
                VStack(alignment: .leading, spacing: 6) {
                    SectionTitle(title: String(localized: "Temperatures")) {
                        Text(fanText(t)).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2).monospacedDigit()
                            .help("Fan speed is read only; Sightglass never changes it.")
                    }
                    let sensors = t?.sensors ?? []
                    if sensors.isEmpty {
                        QuietNote(text: t?.cpuTemperatureCelsius.reason ?? String(localized: "Reading the sensors…"))
                    } else {
                        ForEach(sensors) { sensor in
                            HStack(spacing: 10) {
                                Text(sensor.name).frame(width: 118, alignment: .leading).lineLimit(1).foregroundStyle(Tokens.Palette.text2)
                                HeatStrip(celsius: sensor.celsius)
                                Text((t?.cpuTemperatureCelsius.isEstimated ?? false ? "≈ " : "") + "\(Int(sensor.celsius.rounded())) °C")
                                    .frame(width: 52, alignment: .trailing).monospacedDigit().fontDesign(Look.current.fontDesign)
                                    .foregroundStyle(sensor.celsius >= 60 ? Tokens.Palette.power : Tokens.Palette.text1)
                            }
                            .font(.system(size: 12))
                            .padding(.horizontal, 4)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("\(sensor.name) \(Int(sensor.celsius.rounded())) degrees")
                        }
                    }
                }
                }
            }
            let sec_owners = Group {
                VStack(alignment: .leading, spacing: 2) {
                    SectionTitle(title: String(localized: "Using energy")) {
                        OwnerListSwitch(mode: $listMode)
                        Button("All ›") { coordinator.openInWindow(.power) }
                            .buttonStyle(.plain).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2)
                    }
                    let rows = Array(model.energyOwners.prefix(Look.current.ownerRows - 1))
                    if listMode == .processes {
                        ProcessRows(attribution: model.snapshot?.attribution, measure: .energy, color: Tokens.Palette.power, limit: Look.current.ownerRows - 1)
                    } else if rows.isEmpty {
                        QuietNote(text: String(localized: "Measuring energy per app…"))
                    } else {
                        let top = max(rows.compactMap(\.energyWatts.value).max() ?? 1, 0.5)
                        ForEach(rows) { o in
                            ExpandableOwner(id: o.id, expanded: $expanded, attribution: model.snapshot?.attribution, measure: .energy, color: Tokens.Palette.power) {
                                OwnerRow(owner: o, value: .watts(o.energyWatts), detail: ownerDetail(o),
                                         fraction: (o.energyWatts.value ?? 0) / top, color: Tokens.Palette.power,
                                         trailingNote: share(o, of: b?.systemPowerWatts.value), trend: .energy)
                                    .help("CPU energy of this owner's processes")
                            }
                        }
                        // The apps below the listed rows as one row: the rest of the system is system
                        // power minus every app, so without it the list would not add up.
                        let rest = ownersNotListed(rows, in: model.snapshot?.attribution)
                        if let more = Self.restEnergy(rest) {
                            MoreOwnersRow(count: rest.count, value: .watts(more),
                                          share: b?.systemPowerWatts.value.map { (more.value ?? 0) / max($0, 0.001) } ?? 0,
                                          color: Tokens.Palette.power)
                        }
                        if let r = model.snapshot?.attribution?.remainder, r.energyWatts.value != nil {
                            RemainderRow(title: String(localized: "Rest of the system"), value: .watts(r.energyWatts),
                                         share: (r.energyWatts.value ?? 0) / max(b?.systemPowerWatts.value ?? 0, 0.001), color: Tokens.Palette.power,
                                         help: String(localized: "System power that no row above accounts for: display, GPU, memory, and processes Sightglass cannot read."))
                        }
                        BatteryImpactEntry(model: model)
                    }
                }
                .processList(active: listMode == .processes || !expanded.isEmpty, model: model)
            }
            // Optional sections in the owner's order (Settings › Menu bar › Module panels).
            ForEach(model.settings.appearance.sections(.power).visible(.power), id: \.self) { section in
                switch section {
                case .battery: sec_battery
                case .graph: sec_graph
                case .temperatures: sec_temperatures
                case .owners: sec_owners
                case .devices:
                    VStack(alignment: .leading, spacing: 6) {
                        SectionTitle(String(localized: "Device batteries"))
                        DeviceBatteriesView().padding(.horizontal, 4)
                    }
                default: EmptyView()
                }
            }
        } footer: {
            // Five ranges need the whole row; the panel's own line sits under them.
            VStack(alignment: .leading, spacing: 6) {
                RangeControl(range: $range)
                    .frame(maxWidth: .infinity, alignment: .leading)
                // Before the first sample the mode is not known: no line, rather than "off".
                if let t {
                    Text(t.lowPowerMode ? "Low Power Mode on" : "Low Power Mode off")
                        .font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2)
                }
            }
        }
        .onChange(of: range, initial: true) { _, new in
            graphPlayhead.reset()
            loadRecorded(new)
            model.requestOwnerWindow(new == .hour ? .energy : nil)
        }
        // Sideways scroll pans a recorded range; a pinch steps between ranges.
        .onChange(of: graphPlayhead.panOffset) { _, _ in loadRecorded(range) }
        .graphNavigation(range: $range, playhead: graphPlayhead)
        .onDisappear { recorded.clear(); recordedOwners.clear(); model.requestOwnerWindow(nil); graphPlayhead.reset() }
        .gpuPower(model: model)
    }

    /// The recorded range's series and owners, ending `panOffset` before now.
    private func loadRecorded(_ range: GraphRange) {
        let end = Date().addingTimeInterval(graphPlayhead.panOffset)
        recorded.load([.systemEnergy], range: range, store: model.historyStore, now: end)
        recordedOwners.load(.energy, band: .systemEnergy, range: range, store: model.historyStore, now: end)
    }

    private func adapterText(_ b: BatteryVitals) -> Shown { .adapter(b) }

    private func share(_ o: OwnerUsage, of systemPower: Double?) -> (String, Chip.Style)? {
        Self.share(o.energyWatts.value, ofSystemPower: systemPower).map { ($0, Chip.Style.plain) }
    }

    /// What the apps a list leaves out use together; nil when none of them reports energy or
    /// they use none, so no row is drawn for them.
    static func restEnergy(_ rest: [OwnerUsage]) -> Reading<Double>? {
        let watts = rest.compactMap(\.energyWatts.value)
        let sum = watts.reduce(0, +)
        guard !watts.isEmpty, sum > 0 else { return nil }
        return rest.contains { $0.energyWatts.isEstimated } ? .estimated(sum) : .measured(sum)
    }

    /// An owner's share of system power, "12%". None when system power is unavailable: a share
    /// of the listed rows' sum would look the same and mean something else.
    static func share(_ watts: Double?, ofSystemPower total: Double?) -> String? {
        guard let watts, let total, total > 0 else { return nil }
        return "\(Format.percent(watts / total))%"
    }

    private func subtitle(_ b: BatteryVitals?, _ t: ThermalVitals?) -> String {
        var parts: [String] = []
        if let b, b.isPresent { parts.append(b.isOnACPower.value == true ? String(localized: "On power adapter") : String(localized: "On battery")) }
        if let p = t?.pressure.value { parts.append(String(localized: "thermal state \(p.rawValue)")) }
        return parts.joined(separator: " · ")
    }

    private func fanText(_ t: ThermalVitals?) -> String {
        switch t?.fans {
        case .measured(let fans), .estimated(let fans):
            let speeds = fans.map { Format.grouped(Int($0.rpm.rounded())) }.joined(separator: " · ")
            return fans.isEmpty ? String(localized: "No fans") : String(localized: "Fans \(speeds) rpm")
        default:
            return ""
        }
    }

    private func battery(_ b: BatteryVitals) -> some View {
        let charge = b.chargeFraction.value
        let charging = b.isCharging.value == true
        // While charging, a brighter band steps around the ring once per sample; none under Reduce Motion.
        let band: Double? = charging && !reduceMotion ? Double((model.snapshot?.sequence ?? 0) % 10) / 10 + 0.1 : nil
        let color = (charge ?? 1) < 0.2 && !charging ? Tokens.Palette.warn : Tokens.Palette.ok
        return HStack(spacing: 14) {
            RingGauge(value: charge, color: color, lineWidth: 6, estimated: b.chargeFraction.isEstimated, band: band) {
                VStack(spacing: 0) {
                    if charging {
                        Image(systemName: "bolt.fill").font(.system(size: 9, weight: .bold)).foregroundStyle(color)
                    }
                    Text(Shown.percent(b.chargeFraction).inline).font(Tokens.Typography.figure(14, .bold)).monospacedDigit()
                }
            }
            .frame(width: 62, height: 62)
            .accessibilityElement()
            .accessibilityLabel("Battery \(Shown.percent(b.chargeFraction).spoken())" + (charging ? ", charging" : ""))
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    LevelSymbol(name: charging ? "battery.100percent.bolt" : "battery.100percent", value: charge, state: charging,
                                color: Tokens.Palette.text2, size: 13)
                    if let left = b.timeRemainingSeconds.value {
                        Text("≈ " + Format.duration(seconds: left)).font(Tokens.Typography.mid)
                        Text("left").font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2)
                    } else if let full = b.timeToFullSeconds.value {
                        Text("≈ " + Format.duration(seconds: full)).font(Tokens.Typography.mid)
                        Text("to full").font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2)
                    } else {
                        Text(charging ? "Charging" : (b.isOnACPower.value == true ? "Charged" : "On battery"))
                            .font(Tokens.Typography.h3)
                    }
                }
                KeyValueRow(key: String(localized: "Health · cycles"),
                            value: Shown(text: "\(Shown.percent(b.healthFraction).inline) · \(b.cycleCount.value.map(String.init) ?? "—")"))
                KeyValueRow(key: String(localized: "Adapter"),
                            value: adapterText(b))
                    .help(b.adapterName ?? "")
            }
        }
        .padding(12)
        .card(radius: 12)
    }
}

extension Shown {
    /// The power adapter, said one way on every screen: its watts, "Not connected" when the
    /// battery says it runs on battery, a dash with the reason otherwise.
    static func adapter(_ b: BatteryVitals) -> Shown {
        if let watts = b.adapterWatts.value { return Shown(text: Format.power(watts).text) }
        if b.isOnACPower.value == false { return Shown(text: String(localized: "Not connected")) }
        return .dash(b.adapterWatts.reason ?? "")
    }
}
