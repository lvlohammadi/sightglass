import Foundation
import Observation
import SightglassEngine

/// What one menu bar item draws. Built on the main actor from the latest snapshot.
/// Everything a cell draws is quantised, so two contents are equal exactly when they
/// would draw the same pixels; the status bar redraws only when the content changes.
struct StatusContent: Equatable {
    struct Cell: Equatable {
        enum Tone: Equatable { case normal, warn, crit, unavailable }
        var label: String
        var value: String
        /// A unit drawn after the value in label style ("MB/s").
        var unit: String = ""
        var tone: Tone = .normal
        /// An SF Symbol drawn in place of the label (labels set to icons).
        var icon: String = ""

        // The graphic (DESIGN.md 16.2).
        var style: ItemStyle = .value
        var options = ItemOptions()
        var resource: Resource? = nil
        /// The level 0...`levelSteps`, or nil when the reading is unavailable.
        var level: Int? = nil
        /// The last minute, oldest first, each 0...`seriesSteps`; nil is a gap.
        var series: [Int?] = []
        /// A second series drawn below the centre line (upload, in a mirrored graph).
        var lower: [Int?] = []
        /// Core loads (0...`seriesSteps`, performance cores first) or memory composition
        /// (shares of 0...`levelSteps`).
        var parts: [Int] = []
        /// How many of `parts` are performance cores.
        var split: Int = 0
        var charging = false
        var estimated = false
        /// Split style: the second line ("↑ 120") and its unit.
        var second: String = ""
        var secondUnit: String = ""

        static let levelSteps = 48
        static let seriesSteps = 28

        var isUnavailable: Bool { tone == .unavailable }
        var needsAttention: Bool { tone == .warn || tone == .crit }
    }

    var health: Health
    var cells: [Cell]
    var isOpen: Bool
    /// In a grouped item, the modules whose panel is open: their cells are highlighted.
    var openModules: Set<Module> = []
    /// The living glyph (DESIGN.md 15.1): liquid level 0...1 and wave liveliness 0...2,
    /// both quantised so the item redraws only when they visibly change.
    var level: Int = 2
    var wave: Int = 0
}

/// What the living glyph shows, derived from one snapshot. Pure, so it is tested.
public enum GlyphLevel {
    /// Steps of the liquid line; the item is redrawn only when the step changes.
    public static let steps = 8

    /// Overall pressure: the highest of CPU use, memory pressure and thermal state, each 0...1.
    public static func pressure(cpu: Double?, memory: MemoryPressure?, thermal: ThermalPressure?) -> Double {
        let memoryScore: Double = switch memory {
        case .normal: 0.25
        case .warning: 0.7
        case .critical: 1
        case nil: 0
        }
        let thermalScore: Double = switch thermal {
        case .nominal: 0
        case .fair: 0.4
        case .serious: 0.75
        case .critical: 1
        case nil: 0
        }
        let cpuScore = min(max(cpu ?? 0, 0), 1)
        return max(cpuScore, memoryScore, thermalScore)
    }

    /// The pressure as a step from 1 to `steps`; never 0, so an idle Mac still shows liquid.
    public static func step(_ pressure: Double) -> Int {
        let clamped = min(max(pressure.isFinite ? pressure : 0, 0), 1)
        return max(1, min(steps, Int((clamped * Double(steps)).rounded(.up))))
    }

    /// Wave liveliness from CPU activity: 0 flat, 1 gentle, 2 lively.
    public static func wave(cpu: Double?) -> Int {
        guard let cpu, cpu.isFinite else { return 0 }
        if cpu < 0.08 { return 0 }
        return cpu < 0.4 ? 1 : 2
    }
}

/// The last minute of every metric a menu bar graph can draw, one value per vitals sample.
/// Fixed size (60 samples per metric, under 4 KB in all); fed from the snapshots the status
/// bar already receives, so nothing new is sampled for it.
@MainActor
final class MenuBarHistory {
    static let length = 60
    static let recorded: [ItemMetric] = [.cpu, .gpu, .memory, .download, .upload, .temperature, .power]
    private var series: [ItemMetric: [Double?]] = [:]
    private var lastSequence: UInt64?

    init() {}

    func record(_ snapshot: Snapshot?) {
        guard let snapshot, snapshot.sequence != lastSequence else { return }
        lastSequence = snapshot.sequence
        for metric in Self.recorded {
            var values = series[metric] ?? []
            values.append(Self.value(metric, snapshot))
            if values.count > Self.length { values.removeFirst(values.count - Self.length) }
            series[metric] = values
        }
    }

    func values(_ metric: ItemMetric) -> [Double?] { series[metric] ?? [] }

    /// Replaces a series, for previews and tests.
    func set(_ metric: ItemMetric, _ values: [Double?]) { series[metric] = Array(values.suffix(Self.length)) }

    static func value(_ metric: ItemMetric, _ s: Snapshot) -> Double? {
        switch metric {
        case .cpu: s.cpu.total.value
        case .gpu: s.gpu.utilization.value
        case .memory: s.memory.usedFraction.value
        case .download: s.network.downBytesPerSecond.value
        case .upload: s.network.upBytesPerSecond.value
        case .temperature: s.thermal.cpuTemperatureCelsius.value
        case .power: s.battery.systemPowerWatts.value
        case .pressure, .network, .disk, .battery, .agents, .aiUsage: nil
        }
    }
}

/// What the menu bar last drew from, for the Settings preview: the same snapshot, history and
/// health the status items use, so the preview draws exactly what the menu bar shows.
@MainActor @Observable
final class MenuBarPreviewFeed {
    static let shared = MenuBarPreviewFeed()
    private(set) var snapshot: Snapshot?
    private(set) var health: Health = .calm
    @ObservationIgnored private(set) var history = MenuBarHistory()

    func update(_ snapshot: Snapshot?, health: Health, history: MenuBarHistory) {
        self.history = history
        if self.snapshot?.sequence != snapshot?.sequence { self.snapshot = snapshot }
        if self.health != health { self.health = health }
    }
}
