import Foundation
import SightglassEngine

// Placeholder: replaced by the demo engine sources.
extension DemoMode {
    /// The engine on demo sources, with a few minutes of history already sampled.
    @MainActor static func sampler() -> Sampler { Sampler(sources: .withNetwork()) }
}
