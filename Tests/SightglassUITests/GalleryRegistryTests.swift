@testable import SightglassUI
import SwiftUI
import Testing

final class RegistryProbeGallery: GalleryEntries {
    override class var entries: [GalleryEntry] {
        [
            GalleryEntry("probe-panel") { _ in Text("probe") },
            GalleryEntry("probe-window", size: CGSize(width: 300, height: 200), frame: .window, galleryOnly: true) { _ in Text("probe") },
            // A second entry with a taken name must not replace the first.
            GalleryEntry("probe-panel", size: CGSize(width: 1, height: 1)) { _ in Text("duplicate") },
        ]
    }
}

@MainActor
@Suite struct GalleryRegistryTests {
    @Test func findsSubclassesInOtherFiles() {
        #expect(GalleryRegistry.providers.contains { $0 == RegistryProbeGallery.self })
    }

    @Test func keepsTheFirstEntryOfAName() {
        // Exact names: another test registers "probe-called" and tests run in parallel.
        let probes = GalleryRegistry.all.filter { ["probe-panel", "probe-window"].contains($0.name) }
        #expect(probes.map(\.name) == ["probe-panel", "probe-window"])
        #expect(probes.first?.size == nil)
        #expect(probes.last?.galleryOnly == true)
        #expect(probes.last?.frame == .window)
    }

    @Test func registeredByCallComesFirst() {
        GalleryRegistry.register(GalleryEntry("probe-called") { _ in Text("called") })
        let names = GalleryRegistry.all.map(\.name)
        #expect(names.firstIndex(of: "probe-called") ?? .max < names.firstIndex(of: "probe-panel") ?? 0)
    }
}
