import Foundation
import SightglassEngine
@testable import SightglassUI
import Testing

/// The Overview's owner table re-lays out only when what it shows changes.
@MainActor @Suite struct OwnersTableEqualityTests {
    func usage(cpu: Double, memory: UInt64 = 200 << 20) -> OwnerUsage {
        var o = OwnerUsage.empty(owner: Owner(id: OwnerID(kind: .app, key: "com.example.browser"), name: "Browser"))
        o.cpu = .measured(cpu); o.memoryBytes = memory
        return o
    }

    func table(_ owners: [OwnerUsage]) -> OwnersTable {
        OwnersTable(owners: owners, columns: [.cpu, .memory, .energy, .disk, .network], cores: 11)
    }

    @Test func sameShownFiguresAreEqual() {
        // 0.31234 and 0.31236 of a core print the same and draw the same bar.
        #expect(table([usage(cpu: 0.31234), usage(cpu: 0.05)]) == table([usage(cpu: 0.31236), usage(cpu: 0.05)]))
    }

    @Test func aChangedFigureIsNotEqual() {
        #expect(table([usage(cpu: 0.31)]) != table([usage(cpu: 0.52)]))
        #expect(table([usage(cpu: 0.31, memory: 200 << 20)]) != table([usage(cpu: 0.31, memory: 900 << 20)]))
    }
}
