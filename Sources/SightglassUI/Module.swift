import SightglassEngine
import SwiftUI

/// Something that can have its own menu bar item and its own panel.
enum Module: String, CaseIterable, Codable, Identifiable, Sendable {
    /// The combined item: health glyph and up to three values, opening the overview panel.
    case overview
    case cpu, memory, network, disk, power
    case developer, ai

    var id: String { rawValue }

    var title: String {
        switch self {
        case .developer: String(localized: "Developer")
        case .ai: String(localized: "AI")
        case .overview: String(localized: "This Mac")
        case .cpu: String(localized: "CPU")
        case .memory: String(localized: "Memory")
        case .network: String(localized: "Network")
        case .disk: String(localized: "Disk")
        case .power: String(localized: "Power and heat")
        }
    }

    /// The short label inside a separate menu bar item.
    var menuLabel: String {
        switch self {
        case .developer: String(localized: "DEV")
        case .ai: String(localized: "AI")
        case .overview: ""
        case .cpu: String(localized: "CPU")
        case .memory: String(localized: "MEM")
        case .network: String(localized: "NET")
        case .disk: String(localized: "SSD")
        case .power: String(localized: "PWR")
        }
    }

    var settingsTitle: String {
        switch self {
        case .developer: String(localized: "Developer")
        case .ai: String(localized: "AI")
        case .overview: String(localized: "Combined item (overview)")
        case .cpu: String(localized: "CPU and GPU")
        case .memory: String(localized: "Memory")
        case .network: String(localized: "Network")
        case .disk: String(localized: "Disk")
        case .power: String(localized: "Power and heat")
        }
    }

    var symbol: String {
        switch self {
        case .overview: "gauge.with.dots.needle.33percent"
        case .cpu: "cpu"
        case .memory: "memorychip"
        case .network: "network"
        case .disk: "internaldrive"
        case .power: "bolt"
        case .developer: "chevron.left.forwardslash.chevron.right"
        case .ai: "sparkles"
        }
    }

    var color: Color {
        switch self {
        case .developer, .ai: Tokens.Palette.accent
        case .overview: Tokens.Palette.text1
        case .cpu: Tokens.Palette.cpu
        case .memory: Tokens.Palette.memory
        case .network: Tokens.Palette.network
        case .disk: Tokens.Palette.disk
        case .power: Tokens.Palette.power
        }
    }

    /// The main window area that shows the same view in full.
    var windowArea: WindowArea {
        switch self {
        case .overview: .overview
        case .cpu: .cpu
        case .memory: .memory
        case .network: .network
        case .disk: .disk
        case .power: .power
        case .developer: .developer
        case .ai: .ai
        }
    }
}

/// Areas of the main window. The window is secondary: every area also has a panel.
enum WindowArea: String, CaseIterable, Identifiable, Sendable {
    case overview, cpu, memory, network, disk, power
    case timeline, apps, insights, developer, ai, packages, alerts

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: String(localized: "Overview")
        case .cpu: String(localized: "CPU")
        case .memory: String(localized: "Memory")
        case .network: String(localized: "Network")
        case .disk: String(localized: "Disk")
        case .power: String(localized: "Power and heat")
        case .timeline: String(localized: "Timeline")
        case .apps: String(localized: "Apps")
        case .insights: String(localized: "Insights")
        case .developer: String(localized: "Developer")
        case .ai: String(localized: "AI")
        case .packages: String(localized: "Packages")
        case .alerts: String(localized: "Alerts")
        }
    }

    var symbol: String {
        switch self {
        case .overview: "gauge.with.dots.needle.33percent"
        case .cpu: "cpu"
        case .memory: "memorychip"
        case .network: "network"
        case .disk: "internaldrive"
        case .power: "bolt"
        case .timeline: "chart.xyaxis.line"
        case .apps: "square.grid.2x2"
        case .insights: "lightbulb"
        case .developer: "chevron.left.forwardslash.chevron.right"
        case .ai: "sparkles"
        case .packages: "shippingbox"
        case .alerts: "bell"
        }
    }

    /// Every area can be opened; an area still being built shows the standard empty state.
    var isAvailable: Bool { true }

    var module: Module? { Module(rawValue: rawValue) }
}

/// What the combined item shows in its three value columns.
enum CombinedValue: String, CaseIterable, Codable, Sendable {
    case cpu, memory, download, upload, gpu, temperature, power

    var label: String {
        switch self {
        case .cpu: String(localized: "CPU")
        case .memory: String(localized: "MEM")
        case .download: "↓"
        case .upload: "↑"
        case .gpu: String(localized: "GPU")
        case .temperature: String(localized: "TMP")
        case .power: String(localized: "PWR")
        }
    }

    var title: String {
        switch self {
        case .cpu: String(localized: "CPU use")
        case .memory: String(localized: "Memory used")
        case .download: String(localized: "Download rate")
        case .upload: String(localized: "Upload rate")
        case .gpu: String(localized: "GPU use")
        case .temperature: String(localized: "CPU temperature")
        case .power: String(localized: "System power")
        }
    }
}
