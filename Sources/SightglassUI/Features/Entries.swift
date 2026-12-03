import SightglassDeveloper
import SightglassEngine
import SwiftUI

// Hosts for the signature history features where the panels and window place them. Each
// keeps its feature model in @State, so a host's redraws do not restart a load.

/// Rewind (DESIGN 15.2): replay the recorded hour.
struct RewindEntry: View {
    @State private var rewind: RewindModel
    init(model: AppModel) { _rewind = State(initialValue: RewindModel.recorded(model)) }
    var body: some View {
        RewindControl(model: rewind)
            // A Shortcut asked for a moment of the last hour: go there, paused.
            .task(id: RewindRequest.shared.pending?.id) {
                guard let fraction = RewindRequest.shared.take() else { return }
                await rewind.prepare()
                await rewind.seek(to: fraction)
            }
    }
}

/// Battery impact (DESIGN 15.7): draws nothing on mains power.
struct BatteryImpactEntry: View {
    @State private var impact: BatteryImpactModel
    init(model: AppModel) { _impact = State(initialValue: BatteryImpactModel(source: model)) }
    var body: some View { BatteryImpactColumn(model: impact) }
}

/// Share a moment (DESIGN 15.8): the stretch given, or the last `length` seconds. A host that
/// shows a selection passes it and adds `.id(range)`, so a new stretch builds a new moment.
struct ShareEntry: View {
    @State private var share: ShareMomentModel
    init(model: AppModel, length: TimeInterval = 3_600) {
        let end = Date()
        self.init(model: model, range: DateInterval(start: end.addingTimeInterval(-length), end: end))
    }
    init(model: AppModel, range: DateInterval) {
        _share = State(initialValue: ShareMomentModel.recorded(range, model: model))
    }
    var body: some View { ShareMomentButton(model: share) }
}

/// Share on a receipt: the receipt's figures as an image or JSON, once it has loaded.
struct ReceiptShareButton: View {
    var receipt: ReceiptModel
    @State private var share: ShareMomentModel?
    var body: some View {
        Group {
            if let share { ShareMomentButton(model: share) }
        }
        .task(id: receipt.current != nil) {
            if receipt.current != nil, share == nil { share = ShareMomentModel(moment: .receipt(receipt)) }
        }
    }
}

/// Receipts (DESIGN 15.5): the last finished work units, one card each, beside the previous
/// similar run.
struct RecentReceipts: View {
    var model: AppModel
    var limit = 2
    /// Finished units, oldest first, kept by the caller for as long as its view lives. Nil reads
    /// the latest snapshot, which only carries the units that ended since the snapshot before it.
    var finished: [WorkUnit]? = nil

    var body: some View {
        let finished = self.finished ?? model.developer.value?.finishedWorkUnits ?? []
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
