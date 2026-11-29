import AppKit
import Testing
@testable import SightglassUI

@MainActor @Suite struct PinnedPanelMemoryTests {
    let main = CGRect(x: 0, y: 0, width: 1512, height: 944)
    let right = CGRect(x: 1512, y: 0, width: 1920, height: 1080)
    let size = CGSize(width: 400, height: 500)

    @Test func aPlaceOnScreenIsKept() {
        let point = CGPoint(x: 900, y: 800)
        #expect(PinnedPanelMemory.restored(topLeft: point, size: size, screens: [main]) == point)
    }

    @Test func aPanelHangingOffTheEdgeIsMovedFullyOn() {
        let point = PinnedPanelMemory.restored(topLeft: CGPoint(x: 1300, y: 900), size: size, screens: [main])
        #expect(point == CGPoint(x: 1112, y: 900))
    }

    @Test func aPlaceOnADisplayThatIsGoneIsDropped() {
        #expect(PinnedPanelMemory.restored(topLeft: CGPoint(x: 2500, y: 900), size: size, screens: [main]) == nil)
    }

    @Test func theScreenHoldingMostOfTheHeaderWins() {
        let point = PinnedPanelMemory.restored(topLeft: CGPoint(x: 1450, y: 900), size: size, screens: [main, right])
        #expect(point == CGPoint(x: 1512, y: 900))
    }

    @Test func pinnedModulesAndPlacesAreRemembered() {
        let defaults = UserDefaults(suiteName: "sightglass.test.pins.\(UUID().uuidString)")!
        let memory = PinnedPanelMemory(defaults: defaults)
        let panel = NSPanel(contentRect: NSRect(x: 100, y: 200, width: 400, height: 300), styleMask: [.borderless],
                            backing: .buffered, defer: true)
        memory.pin(panel, module: .cpu)
        memory.pin(panel, module: .memory)
        #expect(memory.pinnedModules == [.cpu, .memory])
        #expect(memory.savedTopLeft(.cpu) == CGPoint(x: 100, y: 500))
        memory.unpin(.cpu)
        #expect(PinnedPanelMemory(defaults: defaults).pinnedModules == [.memory])
        #expect(memory.savedTopLeft(.cpu) == CGPoint(x: 100, y: 500))
    }
}
