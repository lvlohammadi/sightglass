import Foundation
import SightglassEngine

// Placeholder: replaced by the demo store fixtures.
extension DemoMode {
    @MainActor static func stores() -> ModuleStores { ModuleStores() }
    static func networkSource() -> any NetworkFeedSource { LiveNetworkSource() }
    static func aiSource() -> any AIFeedSource { LiveAISource() }
}
