import Foundation
import SightglassEngine

/// Turns a snapshot into what each menu bar item draws and says to VoiceOver. The text of
/// every number is formatted exactly as before; a style only adds a shape beside it.
@MainActor
enum StatusContentBuilder {
    typealias Cell = StatusContent.Cell

    /// An item made of cells (the combined item, or a module's own item).
    static func item(_ module: Module, _ s: Snapshot?, cells specs: [CellSpec], health: Health, isOpen: Bool,
                     history: MenuBarHistory? = nil) -> StatusContent {
        let pressure = GlyphLevel.pressure(cpu: s?.cpu.total.value, memory: s?.memory.pressure.value, thermal: s?.thermal.pressure.value)
        let label = module == .overview ? nil : module.menuLabel
        return StatusContent(health: module == .overview ? health : .calm,
                             cells: specs.map { cell($0, s, history: history, moduleLabel: label) },
                             isOpen: isOpen, level: GlyphLevel.step(pressure), wave: GlyphLevel.wave(GlyphLevel.wave(cpu: s?.cpu.total.value)))
    }

    /// A grouped item: every module's cells with their metric labels, highlighted where the
    /// module's panel is open.
    static func group(_ spec: StatusItemSpec, _ s: Snapshot?, health: Health, open: Set<Module>,
                      history: MenuBarHistory? = nil) -> StatusContent {
        var content = item(.overview, s, cells: spec.cells, health: health, isOpen: false, history: history)
        // The Developer figure is drawn with the label its width was measured with: the same in
        // a group as in its own item. A label switched off stays off.
        for index in content.cells.indices where index < spec.cells.count && index < spec.labels.count {
            if spec.cells[index].metric == .agents, !content.cells[index].label.isEmpty { content.cells[index].label = spec.labels[index] }
        }
        content.openModules = open.intersection(spec.owners)
        return content
    }

    /// One cell: the number as text, then the graphic its style draws.
    static func cell(_ spec: CellSpec, _ s: Snapshot?, history: MenuBarHistory?, moduleLabel: String? = nil) -> Cell {
        var c = text(spec.metric, s)
        // A module's own item names the module, except for a figure that belongs to another
        // measure: the Power item showing a temperature says TMP, not PWR.
        if let moduleLabel, spec.metric != .pressure, !spec.metric.keepsOwnLabel { c.label = moduleLabel }
        c.style = spec.style
        c.options = spec.options
        c.resource = spec.metric.resource
        applyOptions(&c, spec)
        guard let s else { return c }
        c.estimated = isEstimated(spec.metric, s)
        if let level = level(spec.metric, s) {
            c.level = Int((min(max(level, 0), 1) * Double(Cell.levelSteps)).rounded())
        }
        switch spec.style {
        case .graph:
            if spec.metric == .network {
                let down = history?.values(.download) ?? [], up = history?.values(.upload) ?? []
                let ceiling = rateCeiling(down + up)
                c.series = quantise(down, ceiling: ceiling)
                c.lower = quantise(up, ceiling: ceiling)
            } else if let history {
                c.series = series(spec.metric, history.values(spec.metric))
            }
        case .bars where spec.metric == .cpu:
            let ordered = s.cpu.cores.filter { $0.kind == .performance } + s.cpu.cores.filter { $0.kind == .efficiency }
            c.parts = ordered.map { Int(((min(max($0.usage.value ?? 0, 0), 1)) * Double(Cell.seriesSteps)).rounded()) }
            c.split = ordered.filter { $0.kind == .performance }.count
            if ordered.allSatisfy({ !$0.usage.isAvailable }) { c.parts = [] }
        case .segments where spec.metric == .memory:
            c.parts = composition(s.memory)
        case .segments where spec.metric == .battery, .ring where spec.metric == .battery, .value where spec.metric == .battery:
            c.charging = s.battery.isCharging.value == true
        case .split:
            let up = rate("↑", s.network.upBytesPerSecond)
            c.second = up.value
            c.secondUnit = spec.options.showUnit ? up.unit : ""
        case .level where spec.metric != .pressure:
            // A module's glyph: its liquid follows the module's own figure.
            break
        default:
            break
        }
        return c
    }

    // MARK: Text, unchanged from the text-only item

    static func text(_ metric: ItemMetric, _ s: Snapshot?) -> Cell {
        if metric == .agents { return agents(AgentFigureFeed.current) }
        if metric == .aiUsage { return aiUsage(AIFigureFeed.current, incident: AIFigureFeed.incident) }
        guard let s else { return Cell(label: metric.label, value: metric == .pressure ? "" : "—", tone: .unavailable) }
        switch metric {
        case .pressure:
            return Cell(label: "", value: "", tone: .normal)
        case .cpu:
            return percent(metric.label, s.cpu.total)
        case .gpu:
            return percent(metric.label, s.gpu.utilization)
        case .memory:
            var c = percent(metric.label, s.memory.usedFraction)
            switch s.memory.pressure.value {
            case .warning: c.tone = .warn
            case .critical: c.tone = .crit
            default: break
            }
            return c
        case .download, .network:
            var c = rate("↓", s.network.downBytesPerSecond)
            if metric == .network { c.label = metric.label }
            return c
        case .upload:
            return rate("↑", s.network.upBytesPerSecond)
        case .temperature:
            guard let t = s.thermal.cpuTemperatureCelsius.value else { return Cell(label: metric.label, value: "—", tone: .unavailable) }
            var c = Cell(label: metric.label, value: (s.thermal.cpuTemperatureCelsius.isEstimated ? "≈" : "") + "\(Int(t.rounded()))°")
            switch s.thermal.pressure.value {
            case .serious: c.tone = .warn
            case .critical: c.tone = .crit
            default: break
            }
            return c
        case .power:
            guard let w = s.battery.systemPowerWatts.value else { return Cell(label: metric.label, value: "—", tone: .unavailable) }
            return Cell(label: metric.label, value: (s.battery.systemPowerWatts.isEstimated ? "≈" : "") + menuWatts(w), unit: "W")
        case .disk:
            var c = diskCell(s)
            c.label = metric.label
            return c
        case .battery:
            guard s.battery.isPresent else { return Cell(label: metric.label, value: "—", tone: .unavailable) }
            var c = percent(metric.label, s.battery.chargeFraction)
            if let charge = s.battery.chargeFraction.value, charge < 0.1, s.battery.isCharging.value != true { c.tone = .warn }
            return c
        case .agents:
            return agents(AgentFigureFeed.current)
        case .aiUsage:
            return aiUsage(AIFigureFeed.current, incident: AIFigureFeed.incident)
        }
    }

    /// "AI 81%" (amber from 75%, red from 90%), "AI 2" running agents, the glyph alone when
    /// nothing is known, "—" before the stores have been read.
    /// A provider incident adds "!" in the warning tone (red stays red), as the agents cell marks a waiting session.
    static func aiUsage(_ figure: AIFigure?, incident: Bool = false) -> Cell {
        let label = ItemMetric.aiUsage.label
        var c: Cell
        switch figure {
        case nil: c = Cell(label: label, value: "—", tone: .unavailable)
        case .limit(let used)?:
            c = Cell(label: label, value: Format.percent(used) + "%")
            if used >= 0.9 { c.tone = .crit } else if used >= 0.75 { c.tone = .warn }
        case .agents(let n)?: c = Cell(label: label, value: "\(n)")
        case .none?: c = Cell(label: label, value: "")
        }
        guard incident else { return c }
        c.value = (c.value == "—" ? "" : c.value) + "!"
        if c.tone != .crit { c.tone = .warn }
        return c
    }

    /// "AGT 3", or "AGT 3!" in the warning tone when a session waits for the user.
    static func agents(_ figure: AgentFigure?) -> Cell {
        let label = ItemMetric.agents.label
        guard let figure else { return Cell(label: label, value: "—", tone: .unavailable) }
        guard figure.waiting > 0 else { return Cell(label: label, value: "\(figure.running)") }
        return Cell(label: label, value: "\(figure.running)!", tone: .warn)
    }

    private static func percent(_ label: String, _ reading: Reading<Double>) -> Cell {
        guard let v = reading.value else { return Cell(label: label, value: "—", tone: .unavailable) }
        return Cell(label: label, value: (reading.isEstimated ? "≈" : "") + Format.percent(v) + "%")
    }

    /// "↓ 4.2 MB/s" or "↓ 340 KB/s": the value keeps at most three digits.
    private static func rate(_ arrow: String, _ reading: Reading<Double>) -> Cell {
        guard let v = reading.value else { return Cell(label: "", value: "\(arrow) —", tone: .unavailable) }
        let mark = reading.isEstimated ? "≈" : ""
        let figure = menuRate(v)
        return Cell(label: "", value: "\(arrow) \(mark)\(figure.value)", unit: figure.unit)
    }

    /// A rate's number and unit for the menu bar: at most three digits in every unit, as the
    /// cell's width is measured (`StatusItemMetrics.rateCases`). Each unit starts where the one
    /// below would round up to 1000 of itself: never "1000 KB/s" or "1200 MB/s".
    static func menuRate(_ bytesPerSecond: Double) -> (value: String, unit: String) {
        guard bytesPerSecond.isFinite else { return ("—", "KB/s") }
        if bytesPerSecond >= 999.5e6 { return (Format.megabytesPerSecond(bytesPerSecond / 1e3), "GB/s") }
        if bytesPerSecond >= 999.5e3 { return (Format.megabytesPerSecond(bytesPerSecond), "MB/s") }
        return (Format.fixed(bytesPerSecond / 1e3, decimals: 0), "KB/s")
    }

    /// One decimal below 10 W, whole watts above; never "0" for a non-zero reading.
    static func menuWatts(_ w: Double) -> String {
        w >= 9.95 ? Format.fixed(w, decimals: 0) : Format.fixed(w, decimals: 1)
    }

    private static func diskCell(_ s: Snapshot?) -> Cell {
        guard let boot = s?.disk.bootVolume else { return Cell(label: "", value: "—", tone: .unavailable) }
        // Decimal units, as Finder shows free space.
        let figure = menuDisk(boot.shownFreeBytes)
        let freeFraction = Double(boot.shownFreeBytes) / Double(max(boot.totalBytes, 1))
        return Cell(label: "", value: figure.value, unit: figure.unit, tone: freeFraction < 0.05 ? .crit : (freeFraction < 0.10 ? .warn : .normal))
    }

    /// Free space for the menu bar: whole gigabytes, then terabytes with one decimal up to
    /// "99.9 TB" and whole from there, so the number never passes the width it is measured with.
    static func menuDisk(_ bytes: UInt64) -> (value: String, unit: String) {
        let gb = Double(bytes) / 1e9
        guard gb >= 999.5 else { return (Format.fixed(gb, decimals: 0), "GB") }
        let tb = gb / 1000
        return (Format.fixed(tb, decimals: tb >= 99.95 ? 0 : 1), "TB")
    }

    /// Label, unit and number switched off as the options say. The number's own text never changes.
    static func applyOptions(_ c: inout Cell, _ spec: CellSpec) {
        if !spec.options.showLabel { c.label = "" }
        if !spec.options.showUnit {
            c.unit = ""
            if c.value.hasSuffix("%") || c.value.hasSuffix("°") { c.value.removeLast() }
            if c.value.hasSuffix(" G") || c.value.hasSuffix(" T") { c.value.removeLast(2) }
        }
        if !spec.drawsText { c.value = ""; c.unit = "" }
    }

    // MARK: Graphic data

    private static func isEstimated(_ metric: ItemMetric, _ s: Snapshot) -> Bool {
        switch metric {
        case .cpu: s.cpu.total.isEstimated
        case .gpu: s.gpu.utilization.isEstimated
        case .memory: s.memory.usedFraction.isEstimated
        case .download, .network: s.network.downBytesPerSecond.isEstimated
        case .upload: s.network.upBytesPerSecond.isEstimated
        case .temperature: s.thermal.cpuTemperatureCelsius.isEstimated
        case .power: s.battery.systemPowerWatts.isEstimated
        case .battery: s.battery.chargeFraction.isEstimated
        case .disk, .pressure, .agents, .aiUsage: false
        }
    }

    /// The 0...1 level a ring, bar, dot or glyph shows; nil when unavailable.
    static func level(_ metric: ItemMetric, _ s: Snapshot) -> Double? {
        switch metric {
        case .pressure: GlyphLevel.pressure(cpu: s.cpu.total.value, memory: s.memory.pressure.value, thermal: s.thermal.pressure.value)
        case .cpu: s.cpu.total.value
        case .gpu: s.gpu.utilization.value
        case .memory: s.memory.usedFraction.value
        case .disk: s.disk.bootVolume.map { 1 - Double($0.availableBytes) / Double(max($0.totalBytes, 1)) }
        case .battery: s.battery.isPresent ? s.battery.chargeFraction.value : nil
        case .temperature: s.thermal.cpuTemperatureCelsius.value.map { ($0 - 25) / 80 }
        case .download, .network: s.network.downBytesPerSecond.value.map { rateLevel($0) }
        case .upload: s.network.upBytesPerSecond.value.map { rateLevel($0) }
        case .power: s.battery.systemPowerWatts.value.map { min($0 / 60, 1) }
        case .agents: nil
        case .aiUsage: if case .limit(let used)? = AIFigureFeed.current { used } else { nil }
        }
    }

    /// Rates on a log scale from 1 KB/s to 1 GB/s, so a dot or bar says "busy" without a ceiling.
    static func rateLevel(_ bytesPerSecond: Double) -> Double {
        guard bytesPerSecond > 1_000 else { return 0 }
        return min(log10(bytesPerSecond / 1_000) / 6, 1)
    }

    private static func series(_ metric: ItemMetric, _ values: [Double?]) -> [Int?] {
        switch metric {
        case .cpu, .gpu, .memory: quantise(values, ceiling: 1)
        case .download, .upload: quantise(values, ceiling: rateCeiling(values))
        case .temperature: quantise(values.map { $0.map { $0 - 25 } }, ceiling: 80)
        case .power: quantise(values, ceiling: max((values.compactMap { $0 }.max() ?? 0) * 1.15, 5))
        default: []
        }
    }

    /// The window's peak plus headroom, never below 20 KB/s so idle noise stays flat.
    static func rateCeiling(_ values: [Double?]) -> Double { max((values.compactMap { $0 }.max() ?? 0) * 1.15, 20_000) }

    static func quantise(_ values: [Double?], ceiling: Double) -> [Int?] {
        let steps = Double(Cell.seriesSteps)
        return values.map { v in
            guard let v, v.isFinite, ceiling > 0 else { return nil }
            return Int((min(max(v / ceiling, 0), 1) * steps).rounded())
        }
    }

    /// App, wired, compressed, cached and free as shares of total memory, in level steps.
    static func composition(_ m: MemoryVitals) -> [Int] {
        let total = Double(max(m.totalBytes, 1))
        let parts = [m.appBytes, m.wiredBytes, m.compressedBytes, m.cachedBytes, m.freeBytes]
        guard parts.contains(where: \.isAvailable) else { return [] }
        return parts.map { Int((Double($0.value ?? 0) / total * Double(Cell.levelSteps)).rounded()) }
    }

    // MARK: VoiceOver

    /// One sentence for VoiceOver, e.g. "CPU 23 percent, memory 71 percent, download 4.2 megabytes per second."
    static func spoken(_ module: Module, _ s: Snapshot?, cells: [CellSpec]) -> String {
        guard let s else { return "Sightglass, starting" }
        let phrases = cells.map { phrase($0.metric, s) }.filter { !$0.isEmpty }
        let prefix = module == .overview ? "Sightglass" : "Sightglass \(module.title.lowercased())"
        return phrases.isEmpty ? prefix : prefix + ": " + phrases.joined(separator: ", ")
    }

    /// "2 agents running, 1 waiting for you".
    static func agentsPhrase(_ figure: AgentFigure?) -> String {
        guard let figure else { return "agents unavailable" }
        let running = figure.running == 1 ? "1 agent running" : "\(figure.running) agents running"
        return figure.waiting > 0 ? running + ", \(figure.waiting) waiting for you" : running
    }

    /// "coding-tool limit 81 percent used", "2 coding agents running".
    static func aiUsagePhrase(_ figure: AIFigure?) -> String {
        switch figure {
        case nil: "coding-tool usage unavailable"
        case .limit(let used)?: "coding-tool limit \(Format.percent(used)) percent used"
        case .agents(let n)?: n == 1 ? "1 coding agent running" : "\(n) coding agents running"
        case .none?: ""
        }
    }

    static func phrase(_ metric: ItemMetric, _ s: Snapshot) -> String {
        func pct(_ r: Reading<Double>) -> String { r.value.map { "\(Format.percent($0)) percent" } ?? "unavailable" }
        func rate(_ r: Reading<Double>) -> String {
            guard let v = r.value else { return "unavailable" }
            if v >= 1e6 { return "\(Format.megabytesPerSecond(v)) megabytes per second" }
            let kb = Format.fixed(v / 1e3, decimals: 0)
            return kb.hasPrefix("<") ? "less than 1 kilobyte per second" : "\(kb) kilobytes per second"
        }
        switch metric {
        case .pressure:
            let p = GlyphLevel.pressure(cpu: s.cpu.total.value, memory: s.memory.pressure.value, thermal: s.thermal.pressure.value)
            return p >= 0.7 ? "under pressure" : (p >= 0.4 ? "busy" : "calm")
        case .cpu: return "CPU \(pct(s.cpu.total))"
        case .gpu: return "GPU \(pct(s.gpu.utilization))"
        case .memory: return "memory \(pct(s.memory.usedFraction))" + (s.memory.pressure.value.map { $0 == .normal ? "" : ", pressure \($0.rawValue)" } ?? "")
        case .download: return "download \(rate(s.network.downBytesPerSecond))"
        case .upload: return "upload \(rate(s.network.upBytesPerSecond))"
        case .network: return "download \(rate(s.network.downBytesPerSecond)), upload \(rate(s.network.upBytesPerSecond))"
        case .temperature: return "CPU temperature " + (s.thermal.cpuTemperatureCelsius.value.map { "\(Int($0.rounded())) degrees" } ?? "unavailable")
        case .power: return "system power " + (s.battery.systemPowerWatts.value.map { "\(menuWatts($0).replacingOccurrences(of: "<", with: "less than ")) watts" } ?? "unavailable")
        case .disk:
            guard let boot = s.disk.bootVolume else { return "disk unavailable" }
            return "\(Format.diskBytes(boot.shownFreeBytes).text) free on \(boot.name)"
        case .battery:
            guard s.battery.isPresent else { return "no battery" }
            return "battery \(pct(s.battery.chargeFraction))" + (s.battery.isCharging.value == true ? ", charging" : "")
        case .agents:
            return agentsPhrase(AgentFigureFeed.current)
        case .aiUsage:
            let phrase = aiUsagePhrase(AIFigureFeed.current)
            guard AIFigureFeed.incident else { return phrase }
            return phrase.isEmpty ? "AI provider incident" : phrase + ", AI provider incident" // not-localised
        }
    }
}
