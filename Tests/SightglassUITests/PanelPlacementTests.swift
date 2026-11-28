import CoreGraphics
import Testing
@testable import SightglassUI

@Suite struct PanelPlacementTests {
    // A 1800 × 1169 screen with a 39 pt menu bar, like the 14-inch MacBook Pro here.
    let main = PanelPlacement.Screen(frame: CGRect(x: 0, y: 0, width: 1800, height: 1169),
                                     visible: CGRect(x: 0, y: 0, width: 1800, height: 1130))
    let side = PanelPlacement.Screen(frame: CGRect(x: 1800, y: 0, width: 2560, height: 1440),
                                     visible: CGRect(x: 1800, y: 0, width: 2560, height: 1415))
    let size = CGSize(width: 400, height: 760)

    func inside(_ r: CGRect, _ s: PanelPlacement.Screen) -> Bool {
        r.minX >= s.visible.minX && r.maxX <= s.visible.maxX && r.minY >= s.visible.minY && r.maxY <= s.visible.maxY
    }

    @Test func opensCentredUnderTheItem() {
        let item = CGRect(x: 1300, y: 1130, width: 75, height: 39)
        let f = PanelPlacement.frame(size: size, anchor: item, screens: [main])
        #expect(f.midX == item.midX)
        #expect(f.maxY == item.minY - PanelPlacement.gap)
        #expect(f.size == size)
        #expect(inside(f, main))
    }

    @Test func itemHiddenBehindTheOverflowControlOpensTopRight() {
        // macOS parks hidden items below the screen.
        let hidden = CGRect(x: 874, y: -39, width: 245, height: 39)
        let f = PanelPlacement.frame(size: size, anchor: hidden, screens: [main])
        #expect(inside(f, main))
        #expect(f.maxX == main.visible.maxX - PanelPlacement.margin)
        #expect(f.maxY == main.visible.maxY - PanelPlacement.margin)
        #expect(f.size == size)
    }

    @Test func noAnchorOpensTopRight() {
        let f = PanelPlacement.frame(size: size, anchor: nil, screens: [main])
        #expect(inside(f, main))
        #expect(f.maxY == main.visible.maxY - PanelPlacement.margin)
    }

    @Test func itemAtTheRightEdgeIsClampedOnScreen() {
        let item = CGRect(x: 1760, y: 1130, width: 40, height: 39)
        let f = PanelPlacement.frame(size: size, anchor: item, screens: [main])
        #expect(inside(f, main))
        #expect(f.maxX == main.visible.maxX - PanelPlacement.margin)
    }

    @Test func tallerThanTheScreenIsLimitedWithItsTopVisible() {
        let tall = CGSize(width: 400, height: 3000)
        let f = PanelPlacement.frame(size: tall, anchor: CGRect(x: 1300, y: 1130, width: 75, height: 39), screens: [main])
        #expect(inside(f, main))
        #expect(f.height == main.visible.height - 2 * PanelPlacement.margin)
        #expect(f.maxY <= main.visible.maxY)
    }

    @Test func opensOnTheScreenOfItsItem() {
        let item = CGRect(x: 3900, y: 1416, width: 75, height: 24)
        let f = PanelPlacement.frame(size: size, anchor: item, screens: [main, side])
        #expect(inside(f, side))
        #expect(f.midX == item.midX)
    }

    /// Any anchor, any size: the panel is always entirely on a screen.
    @Test func alwaysOnScreenForRandomInputs() {
        var rng = SplitMix(seed: 42)
        for _ in 0..<2_000 {
            let anchor = CGRect(x: rng.next(in: -500...5000), y: rng.next(in: -500...2000), width: 40, height: 24)
            let s = CGSize(width: 400, height: rng.next(in: 50...4000))
            let f = PanelPlacement.frame(size: s, anchor: rng.next(in: 0...1) < 0.1 ? nil : anchor, screens: [main, side])
            #expect(inside(f, main) || inside(f, side), "\(anchor) \(s) -> \(f)")
        }
    }
}

/// A small deterministic generator for randomised invariant tests.
struct SplitMix {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func nextUInt() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func next(in range: ClosedRange<Double>) -> Double {
        range.lowerBound + Double(nextUInt() >> 11) / Double(1 << 53) * (range.upperBound - range.lowerBound)
    }
}
