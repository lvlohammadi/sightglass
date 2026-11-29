import SightglassDeveloper
import SightglassEngine
import SwiftUI

// Hosts for the signature history features where the panels and window place them. Each
// keeps its feature model in @State, so a host's redraws do not restart a load.

/// Rewind (DESIGN 15.2): replay the recorded hour.
struct RewindEntry: View {
    @State private var rewind: RewindModel
    init(model: AppModel) { _rewind = State(initialValue: RewindModel.recorded(model)) }
    var body: some View { RewindControl(model: rewind) }
}

/// Battery impact (DESIGN 15.7): draws nothing on mains power.
struct BatteryImpactEntry: View {
    @State private var impact: BatteryImpactModel
    init(model: AppModel) { _impact = State(initialValue: BatteryImpactModel(source: model)) }
    var body: some View { BatteryImpactColumn(model: impact) }
}

/// Share a moment (DESIGN 15.8) for the last `length` seconds.
struct ShareEntry: View {
    @State private var share: ShareMomentModel
    init(model: AppModel, length: TimeInterval = 3_600) {
        let end = Date()
        _share = State(initialValue: ShareMomentModel.recorded(DateInterval(start: end.addingTimeInterval(-length), end: end), model: model))
    }
    var body: some View { ShareMomentButton(model: share) }
}

/// Receipts (DESIGN 15.5): the last finished work units, one card each, beside the previous
/// similar run.
struct RecentReceipts: View {
    var model: AppModel
    var limit = 2

    var body: some View {
        let finished = model.developer.value?.finishedWorkUnits ?? []
        let units: [ReceiptUnit] = finished.suffix(limit).reversed().compactMap { unit in
            let previous = finished.last { $0.kind == unit.kind && $0.id != unit.id && ($0.endedAt ?? .distantFuture) < unit.startedAt }
            return ReceiptUnit(unit, previous: previous)
        }
        if !units.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Recent work").capStyle()
                ForEach(units) { RecentReceiptCard(unit: $0, model: model) }
            }
        }
    }
}

private struct RecentReceiptCard: View {
    let unit: ReceiptUnit
    @State private var receipt: ReceiptModel
    init(unit: ReceiptUnit, model: AppModel) {
        self.unit = unit
        _receipt = State(initialValue: ReceiptModel.recorded(unit, model: model))
    }
    var body: some View { ReceiptView(unit: unit, model: receipt, style: .card) }
}
