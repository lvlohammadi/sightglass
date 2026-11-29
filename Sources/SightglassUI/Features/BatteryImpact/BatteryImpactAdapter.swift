import SightglassEngine
import SwiftUI

extension AppModel: BatteryImpactSource {
    /// Battery impact input from the live snapshot: battery state, system power and owners' power.
    var batteryImpactInput: BatteryImpactInput? {
        guard let snapshot else { return nil }
        let owners = (snapshot.attribution?.owners ?? []).map {
            BatteryImpactInput.OwnerPower(id: $0.owner.id, name: $0.owner.name, watts: $0.energyWatts)
        }
        let battery = snapshot.battery
        let onBattery: Reading<Bool> = battery.isPresent ? battery.isOnACPower.map { !$0 } : .measured(false)
        return BatteryImpactInput(onBattery: onBattery, systemWatts: battery.systemPowerWatts,
                                  timeRemainingSeconds: battery.timeRemainingSeconds, owners: owners)
    }
}

/// Fixed input for previews, tests and `--render`.
@MainActor
final class StaticBatteryImpactSource: BatteryImpactSource {
    var batteryImpactInput: BatteryImpactInput?
    init(_ input: BatteryImpactInput?) { batteryImpactInput = input }

    static let onBattery = BatteryImpactInput(
        onBattery: .measured(true), systemWatts: .measured(14.2), timeRemainingSeconds: .estimated(4 * 3_600 + 25 * 60),
        owners: [
            .init(id: OwnerID(kind: .app, key: "safari"), name: "Safari", watts: .measured(2.1)),
            .init(id: OwnerID(kind: .agentSession, key: "claude"), name: "Claude Code", watts: .measured(1.3)),
            .init(id: OwnerID(kind: .app, key: "slack"), name: "Slack", watts: .measured(0.6)),
            .init(id: OwnerID(kind: .app, key: "mail"), name: "Mail", watts: .measured(0.02)),
            .init(id: OwnerID(kind: .app, key: "unknown"), name: "Unknown", watts: .unavailable("Energy not read")),
        ])
}

final class BatteryImpactGallery: GalleryEntries {
    override class var entries: [GalleryEntry] {
        [GalleryEntry("feature-battery-impact") { _ in
            BatteryImpactColumn(model: BatteryImpactModel(source: StaticBatteryImpactSource(StaticBatteryImpactSource.onBattery)))
                .frame(width: 320).padding(12)
        }]
    }
}
