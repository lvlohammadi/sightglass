import Foundation
import SightglassEngine

/// Turns a snapshot into what each menu bar item draws and says to VoiceOver.
@MainActor
enum StatusContentBuilder {
    typealias Cell = StatusContent.Cell

    static func combined(_ s: Snapshot?, values: [CombinedValue], health: Health, isOpen: Bool, glyphOnly: Bool = false) -> StatusContent {
        let pressure = GlyphLevel.pressure(cpu: s?.cpu.total.value, memory: s?.memory.pressure.value, thermal: s?.thermal.pressure.value)
        return StatusContent(health: health, cells: glyphOnly ? [] : values.map { cell(for: $0, s) }, isOpen: isOpen,
                             level: GlyphLevel.step(pressure), wave: GlyphLevel.wave(cpu: s?.cpu.total.value))
    }

    static func module(_ module: Module, _ s: Snapshot?, isOpen: Bool) -> StatusContent {
        let value: CombinedValue? = switch module {
        case .cpu: .cpu
        case .memory: .memory
        case .network: .download
        case .power: .temperature
        case .disk, .overview: nil
        }
        var cell: Cell
        if let value {
            cell = self.cell(for: value, s)
        } else if module == .disk {
            cell = diskCell(s)
        } else {
            cell = Cell(label: "", value: "—", tone: .unavailable)
        }
        cell.label = module.menuLabel
        return StatusContent(health: .calm, cells: [cell], isOpen: isOpen)
    }

    private static func cell(for value: CombinedValue, _ s: Snapshot?) -> Cell {
        guard let s else { return Cell(label: value.label, value: "—", tone: .unavailable) }
        switch value {
        case .cpu:
            return percent(value.label, s.cpu.total)
        case .gpu:
            return percent(value.label, s.gpu.utilization)
        case .memory:
            var c = percent(value.label, s.memory.usedFraction)
            switch s.memory.pressure.value {
            case .warning: c.tone = .warn
            case .critical: c.tone = .crit
            default: break
            }
            return c
        case .download:
            return rate("↓", s.network.downBytesPerSecond)
        case .upload:
            return rate("↑", s.network.upBytesPerSecond)
        case .temperature:
            guard let t = s.thermal.cpuTemperatureCelsius.value else { return Cell(label: value.label, value: "—", tone: .unavailable) }
            var c = Cell(label: value.label, value: (s.thermal.cpuTemperatureCelsius.isEstimated ? "≈" : "") + "\(Int(t.rounded()))°")
            switch s.thermal.pressure.value {
            case .serious: c.tone = .warn
            case .critical: c.tone = .crit
            default: break
            }
            return c
        case .power:
            guard let w = s.battery.systemPowerWatts.value else { return Cell(label: value.label, value: "—", tone: .unavailable) }
            return Cell(label: value.label, value: (s.battery.systemPowerWatts.isEstimated ? "≈" : "") + menuWatts(w), unit: "W")
        }
    }

    private static func percent(_ label: String, _ reading: Reading<Double>) -> Cell {
        guard let v = reading.value else { return Cell(label: label, value: "—", tone: .unavailable) }
        return Cell(label: label, value: (reading.isEstimated ? "≈" : "") + Format.percent(v) + "%")
    }

    /// "↓ 4.2 MB/s" or "↓ 340 KB/s": the value keeps at most three digits.
    private static func rate(_ arrow: String, _ reading: Reading<Double>) -> Cell {
        guard let v = reading.value else { return Cell(label: "", value: "\(arrow) —", tone: .unavailable) }
        let mark = reading.isEstimated ? "≈" : ""
        if v >= 1e6 { return Cell(label: "", value: "\(arrow) \(mark)\(Format.megabytesPerSecond(v))", unit: "MB/s") }
        return Cell(label: "", value: "\(arrow) \(mark)\(Format.fixed(v / 1e3, decimals: 0))", unit: "KB/s")
    }

    /// One decimal below 10 W, whole watts above; never "0" for a non-zero reading.
    static func menuWatts(_ w: Double) -> String {
        w >= 9.95 ? Format.fixed(w, decimals: 0) : Format.fixed(w, decimals: 1)
    }

    private static func diskCell(_ s: Snapshot?) -> Cell {
        guard let boot = s?.disk.bootVolume else { return Cell(label: "", value: "—", tone: .unavailable) }
        // Decimal units, as Finder shows free space.
        let gb = Double(boot.availableBytes) / 1e9
        let text = gb >= 999.5 ? Format.fixed(gb / 1000, decimals: 1) + " T" : Format.fixed(gb, decimals: 0) + " G"
        let freeFraction = Double(boot.availableBytes) / Double(max(boot.totalBytes, 1))
        return Cell(label: "", value: text, tone: freeFraction < 0.05 ? .crit : (freeFraction < 0.10 ? .warn : .normal))
    }

    /// One sentence for VoiceOver, e.g. "CPU 23 percent, memory 71 percent, download 4.2 megabytes per second."
    static func spoken(_ module: Module, _ s: Snapshot?, values: [CombinedValue]) -> String {
        guard let s else { return "Sightglass, starting" }
        func pct(_ r: Reading<Double>) -> String { r.value.map { "\(Format.percent($0)) percent" } ?? "unavailable" }
        func rate(_ r: Reading<Double>) -> String {
            guard let v = r.value else { return "unavailable" }
            if v >= 1e6 { return "\(Format.megabytesPerSecond(v)) megabytes per second" }
            let kb = Format.fixed(v / 1e3, decimals: 0)
            return kb.hasPrefix("<") ? "less than 1 kilobyte per second" : "\(kb) kilobytes per second"
        }
        func phrase(_ v: CombinedValue) -> String {
            switch v {
            case .cpu: "CPU \(pct(s.cpu.total))"
            case .gpu: "GPU \(pct(s.gpu.utilization))"
            case .memory: "memory \(pct(s.memory.usedFraction))" + (s.memory.pressure.value.map { $0 == .normal ? "" : ", pressure \($0.rawValue)" } ?? "")
            case .download: "download \(rate(s.network.downBytesPerSecond))"
            case .upload: "upload \(rate(s.network.upBytesPerSecond))"
            case .temperature: "CPU temperature " + (s.thermal.cpuTemperatureCelsius.value.map { "\(Int($0.rounded())) degrees" } ?? "unavailable")
            case .power: "system power " + (s.battery.systemPowerWatts.value.map { "\(menuWatts($0).replacingOccurrences(of: "<", with: "less than ")) watts" } ?? "unavailable")
            }
        }
        switch module {
        case .overview: return "Sightglass: " + values.map(phrase).joined(separator: ", ")
        case .cpu: return "Sightglass CPU: " + phrase(.cpu)
        case .memory: return "Sightglass memory: " + phrase(.memory)
        case .network: return "Sightglass network: " + phrase(.download) + ", " + phrase(.upload)
        case .power: return "Sightglass power and heat: " + phrase(.temperature) + ", " + phrase(.power)
        case .disk:
            guard let boot = s.disk.bootVolume else { return "Sightglass disk: unavailable" }
            return "Sightglass disk: \(Format.diskBytes(boot.availableBytes).text) free on \(boot.name)"
        }
    }
}
