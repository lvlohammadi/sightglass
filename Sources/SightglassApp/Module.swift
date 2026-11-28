import SightglassEngine
import SwiftUI

/// Something that can have its own menu bar item and its own panel.
enum Module: String, CaseIterable, Codable, Identifiable, Sendable {
    /// The combined item: health glyph and up to three values, opening the overview panel.
    case overview
    case cpu, memory, network, disk, power

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: "This Mac"
        case .cpu: "CPU"
        case .memory: "Memory"
        case .network: "Network"
        case .disk: "Disk"
        case .power: "Power and heat"
        }
    }

    /// The short label inside a separate menu bar item.
    var menuLabel: String {
        switch self {
        case .overview: ""
        case .cpu: "CPU"
        case .memory: "MEM"
        case .network: "NET"
        case .disk: "SSD"
        case .power: "PWR"
        }
    }

    var settingsTitle: String {
        switch self {
        case .overview: "Combined item (overview)"
        case .cpu: "CPU and GPU"
        case .memory: "Memory"
        case .network: "Network"
        case .disk: "Disk"
        case .power: "Power and heat"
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
        }
    }

    var color: Color {
        switch self {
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
        }
    }
}

/// Areas of the main window. The window is secondary: every area also has a panel.
enum WindowArea: String, CaseIterable, Identifiable, Sendable {
    case overview, cpu, memory, network, disk, power
    case timeline, apps, insights, developer, ai

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: "Overview"
        case .cpu: "CPU"
        case .memory: "Memory"
        case .network: "Network"
        case .disk: "Disk"
        case .power: "Power and heat"
        case .timeline: "Timeline"
        case .apps: "Apps"
        case .insights: "Insights"
        case .developer: "Developer"
        case .ai: "AI"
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
        }
    }

    /// Areas that exist in this build. The others are listed, marked as coming later,
    /// and cannot be opened: no page is shown with invented content.
    var isAvailable: Bool {
        switch self {
        case .overview, .cpu, .memory, .network, .disk, .power: true
        default: false
        }
    }

    var module: Module? { Module(rawValue: rawValue) }
}

/// What the combined item shows in its three value columns.
enum CombinedValue: String, CaseIterable, Codable, Sendable {
    case cpu, memory, download, upload, gpu, temperature, power

    var label: String {
        switch self {
        case .cpu: "CPU"
        case .memory: "MEM"
        case .download: "↓"
        case .upload: "↑"
        case .gpu: "GPU"
        case .temperature: "TMP"
        case .power: "PWR"
        }
    }

    var title: String {
        switch self {
        case .cpu: "CPU use"
        case .memory: "Memory used"
        case .download: "Download rate"
        case .upload: "Upload rate"
        case .gpu: "GPU use"
        case .temperature: "CPU temperature"
        case .power: "System power"
        }
    }
}
