import SightglassEngine
import SwiftUI

// The CPU panel's sections as comparable views (docs/overhead.md, "CPU panel"). The panel's body
// runs on every snapshot; each section gets only the values it displays, rounded as displayed,
// and is wrapped in `.equatable()`, so SwiftUI skips the sections whose figures did not change
// instead of diffing the whole tree every second.

/// A level rounded to the steps a drawing can show; nil stays nil.
func displayed(_ value: Double?, step: Double = 0.005) -> Double? {
    guard let value, value.isFinite else { return nil }
    return (value / step).rounded() * step
}

/// The hero gauge and the user, system and idle bars.
struct CPUHeadlineContent: View, Equatable {
    var hero: Shown
    var level: Double?
    var estimated: Bool
    var peak: Double?
    var busy: String?
    var scaleHelp: String
    var user: StatBarValue
    var system: StatBarValue
    var idle: StatBarValue
    var compact: Bool

    struct StatBarValue: Equatable {
        var shown: Shown
        var fraction: Double

        init(_ reading: Reading<Double>?) {
            shown = .percent(reading ?? .unavailable(""))
            fraction = displayed(reading?.value ?? 0, step: 0.01) ?? 0
        }
    }

    var body: some View {
        let size: CGFloat = compact ? 92 : 108
        HStack(alignment: .center, spacing: 16) {
            ArcGauge(value: level, peak: peak, color: Tokens.Palette.cpu, lineWidth: compact ? 7 : 8, estimated: estimated) {
                VStack(spacing: 0) {
                    ValueText(shown: hero, font: Tokens.Typography.figure(compact ? 26 : 30), size: 30,
                              tracking: -0.6, color: Tokens.Palette.cpu)
                    if let busy {
                        Text(busy)
                            .font(.system(size: 10, weight: .medium)).foregroundStyle(Tokens.Palette.text3).monospacedDigit()
                            .help(scaleHelp)
                    }
                }
                .offset(y: 3)
            }
            .frame(width: size, height: size)
            .help(peak.map { String(localized: "Peak in the last hour: \(Format.percent($0))%") } ?? "")
            VStack(alignment: .leading, spacing: 9) {
                bar(String(localized: "User"), user, color: Tokens.Palette.cpu)
                bar(String(localized: "System"), system, color: Tokens.Palette.cpu.opacity(0.6))
                bar(String(localized: "Idle"), idle, color: Tokens.Palette.text3, quiet: true)
            }
        }
        .padding(.horizontal, 4)
    }

    private func bar(_ title: String, _ value: StatBarValue, color: Color, quiet: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).capStyle()
                Spacer()
                InlineValue(shown: value.shown, color: quiet ? Tokens.Palette.text2 : Tokens.Palette.text1)
                    .font(Tokens.Typography.h3)
            }
            ShareBar(fraction: value.fraction, color: color, height: 5)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The core map with the cluster averages. Core loads are rounded to the map's 1% steps.
struct CPUCoresContent: View, Equatable {
    var clusters: String
    var cores: [CoreUsage]
    var performanceFrequency: Reading<Double>
    var efficiencyFrequency: Reading<Double>

    init(_ s: Snapshot?) {
        clusters = "P \(Shown.percent(s?.cpu.performanceAverage ?? .unavailable("")).inline) · E \(Shown.percent(s?.cpu.efficiencyAverage ?? .unavailable("")).inline)"
        cores = (s?.cpu.cores ?? []).map { core in
            var c = core
            c.usage = core.usage.map { displayed($0, step: 0.01) ?? $0 }
            return c
        }
        performanceFrequency = s?.cpu.performanceFrequencyHz ?? .unavailable("")
        efficiencyFrequency = s?.cpu.efficiencyFrequencyHz ?? .unavailable("")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionTitle(title: String(localized: "Cores")) {
                Text(clusters)
                    .font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2).monospacedDigit()
                    .fontDesign(Look.current.fontDesign)
                    .help("Average load of the performance and efficiency cores. The line under each cluster is its frequency, read from IOReport while this panel is open.")
            }
            CoreMap(cores: cores, performanceFrequency: performanceFrequency, efficiencyFrequency: efficiencyFrequency)
        }
    }
}

/// The key-value facts as displayed text.
struct CPUFactsContent: View, Equatable {
    struct Row: Equatable {
        var key: String
        var value: Shown
        var help: String = ""
    }

    var rows: [Row]

    init(_ s: Snapshot?) {
        let load = s?.cpu.loadAverage ?? []
        var rows: [Row] = [
            Row(key: String(localized: "Load 1 · 5 · 15 min"),
                value: load.count == 3 ? Shown(text: load.map { String(format: "%.2f", $0) }.joined(separator: " · ")) : .dash("Load average not reported")),
        ]
        if let a = s?.attribution {
            rows.append(Row(key: String(localized: "Processes · threads"),
                            value: Shown(text: "\(Format.grouped(a.totalProcessCount)) · \(Format.grouped(a.threadCount))"),
                            help: String(localized: "Threads are counted for your own processes; other users' processes need the optional helper.")))
        } else {
            rows.append(Row(key: String(localized: "Processes · threads"), value: .dash("Waiting for a second process sample")))
        }
        rows.append(Row(key: String(localized: "Temperature · thermal state"),
                        value: Shown(text: "\(Shown.celsius(s?.thermal.cpuTemperatureCelsius ?? .unavailable("")).inline) · \(s?.thermal.pressure.value?.rawValue ?? "—")")))
        rows.append(Row(key: String(localized: "Cluster frequency"),
                        value: .clusterFrequency(performance: s?.cpu.performanceFrequencyHz ?? .unavailable(String(localized: "Not read yet")),
                                                 efficiency: s?.cpu.efficiencyFrequencyHz ?? .unavailable(String(localized: "Not read yet"))),
                        help: String(localized: "Average running frequency of the performance and efficiency cores, read only while this view is open.")))
        rows.append(Row(key: String(localized: "Uptime"), value: s?.uptimeSeconds.map { Shown(text: Format.duration(seconds: $0)) } ?? .dash("Boot time not reported")))
        self.rows = rows
    }

    var body: some View {
        KeyValueCard {
            ForEach(rows, id: \.key) { row in
                KeyValueRow(key: row.key, value: row.value).help(row.help)
            }
        }
    }
}

/// The GPU card. Its graph moves every second; the rest only with its figures.
struct CPUGPUContent: View, Equatable {
    var use: Shown
    var level: Double?
    var peak: Double?
    var memory: String
    var series: [Double?]
    var slots: Int
    var spokenSpan: String

    var body: some View {
        HStack(spacing: 12) {
            ArcGauge(value: level, peak: peak, color: Tokens.Palette.gpu, lineWidth: 4.5) {
                LevelSymbol(name: "rectangle.3.group", value: nil, state: 0, color: Tokens.Palette.gpu, size: 11, bounces: false)
            }
            .frame(width: 44, height: 44)
            .help("macOS reports GPU use for the whole machine, not per app.")
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text("GPU").font(Tokens.Typography.h3).foregroundStyle(Tokens.Palette.text1)
                    Spacer()
                    InlineValue(shown: use).font(Tokens.Typography.h3)
                    // The dot is its own text, so a right-to-left layout keeps it between the two.
                    HStack(spacing: 4) {
                        Text(verbatim: "·")
                        Text(verbatim: memory)
                    }
                    .font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2).monospacedDigit()
                }
                Sparkline(values: series, color: Tokens.Palette.gpu, slots: slots, lineWidth: 1.4, fillOpacity: 0.3)
                    .frame(height: 26 * Look.current.graphScale)
                    .accessibilityLabel(String(localized: "GPU use over \(spokenSpan)"))
            }
        }
        .padding(.vertical, 10).padding(.horizontal, 12)
        .card(radius: 12)
    }
}

/// The live owner list: rows, the apps beyond them and the unreadable remainder. Its inputs
/// change with the process sweep (every 2 s), not with every snapshot.
struct CPUOwnersContent: View, Equatable {
    nonisolated let rows: [OwnerUsage]
    nonisolated let values: [Shown]
    nonisolated let top: Double
    nonisolated let trend: Bool
    nonisolated let rest: (count: Int, value: Shown, share: Double)?
    nonisolated let remainder: (value: Shown, share: Double)?
    nonisolated let attribution: Attribution?
    nonisolated let cores: Int
    nonisolated let scale: CPUScale
    nonisolated let expanded: Set<OwnerID>
    let setExpanded: (Set<OwnerID>) -> Void

    nonisolated static func == (a: CPUOwnersContent, b: CPUOwnersContent) -> Bool {
        a.rows == b.rows && a.values == b.values && a.top == b.top && a.trend == b.trend
            && a.rest?.count == b.rest?.count && a.rest?.value == b.rest?.value && a.rest?.share == b.rest?.share
            && a.remainder?.value == b.remainder?.value && a.remainder?.share == b.remainder?.share
            && a.cores == b.cores && a.scale == b.scale && a.expanded == b.expanded
            // The attribution matters only to an opened app row.
            && (a.expanded.isEmpty || a.attribution == b.attribution)
    }

    var body: some View {
        let measure = ProcessMeasure.cpu(cores: cores, scale: scale)
        let binding = Binding(get: { expanded }, set: { setExpanded($0) })
        // The owner list's own spacing: a compared view lays its children out as one block.
        VStack(alignment: .leading, spacing: 2) {
        ForEach(Array(zip(rows, values)), id: \.0.id) { o, value in
            ExpandableOwner(id: o.id, expanded: binding, attribution: attribution, measure: measure, color: Tokens.Palette.cpu) {
                OwnerRow(owner: o, value: value, detail: ownerDetail(o), fraction: (o.cpu.value ?? 0) / top, color: Tokens.Palette.cpu,
                         trend: trend ? .cpu : nil)
            }
        }
        if let rest {
            MoreOwnersRow(count: rest.count, value: rest.value, share: rest.share, color: Tokens.Palette.cpu)
        }
        if let remainder {
            RemainderRow(value: remainder.value, share: remainder.share, color: Tokens.Palette.cpu,
                         help: String(localized: "CPU used by processes of other accounts that apps cannot read without elevated access: WindowServer, Spotlight, the kernel and macOS services. It is the measured total minus every app above, not a guess; short-lived processes that exit between two samples are rare and small next to it."))
        }
        }
    }
}
