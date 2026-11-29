import SightglassEngine

/// What the menu bar items, open panels and the window show, as the engine's feeds: the input
/// `PerformancePolicy` turns into a plan. Pure, so each mapping is a unit test.
enum ScreenDemand {
    /// The feeds behind one value of the combined item.
    static func feeds(for value: CombinedValue) -> Set<Feed> {
        switch value {
        case .cpu: [.cpu]
        case .gpu: [.gpu]
        case .memory: [.memory]
        case .download, .upload: [.network]
        case .temperature: [.sensors]
        case .power: [.battery]
        }
    }

    /// What the menu bar items read. The combined item's glyph follows CPU and memory
    /// pressure; its values follow `combined` unless it shows the glyph only.
    static func menuBarFeeds(enabled: [Module], combined: [CombinedValue], glyphOnly: Bool) -> Set<Feed> {
        var feeds = Set<Feed>()
        for module in enabled {
            switch module {
            case .overview:
                feeds.formUnion([.cpu, .memory])
                if !glyphOnly { for value in combined { feeds.formUnion(Self.feeds(for: value)) } }
            case .cpu: feeds.insert(.cpu)
            case .memory: feeds.insert(.memory)
            case .network: feeds.insert(.network)
            case .disk: feeds.insert(.diskSpace)
            case .power: feeds.insert(.sensors)
            case .developer, .ai: feeds.insert(.processes)
            }
        }
        return feeds
    }

    /// What an open panel shows. Every panel lists owners, so each needs the process sweep.
    static func panelFeeds(_ module: Module) -> Set<Feed> {
        switch module {
        case .overview: Set(Feed.allCases)
        case .cpu: [.cpu, .processes]
        case .memory: [.memory, .processes]
        case .network: [.network, .processes]
        case .disk: [.diskIO, .diskSpace, .processes]
        // GPU power is read on the GPU feed, at full rate while the panel shows it.
        case .power: [.sensors, .battery, .processes, .gpu]
        case .developer, .ai: [.processes]
        }
    }

    static func visibleFeeds(openPanels: Set<Module>, windowShowing: Bool) -> Set<Feed> {
        if windowShowing { return Set(Feed.allCases) }
        return openPanels.reduce(into: Set<Feed>()) { $0.formUnion(panelFeeds($1)) }
    }

    static func demand(enabled: [Module], combined: [CombinedValue], glyphOnly: Bool, menuBarRefresh: Double,
                       openPanels: Set<Module>, windowShowing: Bool) -> Demand {
        Demand(menuBar: menuBarFeeds(enabled: enabled, combined: combined, glyphOnly: glyphOnly),
               menuBarRefresh: menuBarRefresh,
               visible: visibleFeeds(openPanels: openPanels, windowShowing: windowShowing),
               // The CPU panel and the window list threads.
               showsThreads: windowShowing || openPanels.contains(.cpu))
    }
}
