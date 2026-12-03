import SightglassEngine
import SightglassHistory
import SwiftUI

/// Disk: `design/PanelDisk.dc.html`.
struct DiskPanel: View {
    var model: AppModel
    var coordinator: PanelCoordinator
    @State private var range: GraphRange = .live
    @State private var recorded = RecordedSeries()
    @State private var listMode: OwnerListMode = .apps
    @State private var expanded: Set<OwnerID> = []
    @State private var graphPlayhead = GraphPlayhead()

    var body: some View {
        let s = model.snapshot
        let d = s?.disk
        PanelFrame(module: .disk, subtitle: subtitle(d), coordinator: coordinator,
                   condition: model.condition(for: .disk), retry: { model.retry() }) {
            let sec_volumes = Group {
                ForEach(d?.volumes ?? []) { volume in VolumeCard(volume: volume).equatable() }
                if d?.volumes.isEmpty ?? true { QuietNote(text: String(localized: "Reading volume space…")) }
                DiskTimeLeft(model: model)
                DiskDeveloperSpace(model: model) {
                    if !coordinator.isPinned(.disk) { coordinator.close(.disk) }
                    coordinator.actions?.openWindow(.packages)
                }
                PanelFindings(model: model, rules: PanelFindings.disk)
            }
            let sec_activity = Group {
                VStack(alignment: .leading, spacing: 6) {
                    SectionTitle(title: String(localized: "Activity")) {
                        HStack(spacing: 4) {
                            Text("Read \(Shown.rate(d?.readBytesPerSecond ?? .unavailable("")).inline)").foregroundStyle(Tokens.Palette.disk)
                            // The dot is its own text, so a right-to-left layout keeps it between the two.
                            Text(verbatim: "·").foregroundStyle(Tokens.Palette.text2)
                            Text("Write \(Shown.rate(d?.writeBytesPerSecond ?? .unavailable("")).inline)").foregroundStyle(Tokens.Palette.text2)
                        }
                        .font(Tokens.Typography.small).monospacedDigit()
                    }
                    let recordedRange = range.isRecorded
                    MirroredGraph(down: range.slice(recordedRange ? recorded.values(.diskRead) : model.history.diskRead),
                                  up: range.slice(recordedRange ? recorded.values(.diskWrite) : model.history.diskWrite), slots: range.slots,
                                  times: range.sliceTimes(recordedRange ? recorded.times : model.history.times), downColor: Tokens.Palette.disk, floor: 100_000,
                                  playhead: graphPlayhead)
                        .frame(height: 64 * Look.current.graphScale)
                        .background(Tokens.Palette.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .accessibilityElement()
                        .accessibilityLabel("Disk reads and writes over \(range.spokenSpan)")
                        .overlay { RecordedNote(series: recorded, range: range) }
                    PlayheadBar(playhead: graphPlayhead, model: model)
                }
            }
            let sec_owners = Group {
                VStack(alignment: .leading, spacing: 2) {
                    SectionTitle(title: String(localized: "Reading and writing")) {
                        OwnerListSwitch(mode: $listMode)
                        Button("All ›") { coordinator.openInWindow(.disk) }
                            .buttonStyle(.plain).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2)
                    }
                    let rows = model.diskOwners.filter { total($0) > 0 }.prefix(Look.current.ownerRows - 1)
                    if listMode == .processes {
                        ProcessRows(attribution: s?.attribution, measure: .disk, color: Tokens.Palette.disk, limit: Look.current.ownerRows - 1)
                    } else if rows.isEmpty, model.diskOwners.isEmpty {
                        QuietNote(text: String(localized: "Measuring…"))
                    } else if !rows.isEmpty {
                        let top = max(rows.map(total).max() ?? 1, 1)
                        ForEach(Array(rows)) { o in
                            ExpandableOwner(id: o.id, expanded: $expanded, attribution: s?.attribution, measure: .disk, color: Tokens.Palette.disk) {
                                OwnerRow(owner: o, value: Shown.rate(o.diskReadBytesPerSecond.combined(with: o.diskWriteBytesPerSecond, +)), detail: ownerDetail(o),
                                         fraction: total(o) / top, color: Tokens.Palette.disk, trend: .disk)
                            }
                        }
                    }
                }
                .processList(active: listMode == .processes || !expanded.isEmpty, model: model)
            }
            // Optional sections in the owner's order (Settings › Menu bar › Module panels).
            ForEach(model.settings.appearance.sections(.disk).visible(.disk), id: \.self) { section in
                switch section {
                case .volumes: sec_volumes
                case .activity: sec_activity
                case .owners: sec_owners
                case .health: DiskHealthSection()
                default: EmptyView()
                }
            }
        } footer: {
            // Five ranges need the whole row; the panel's own line sits under them.
            VStack(alignment: .leading, spacing: 6) {
                RangeControl(range: $range)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let ssd = s?.thermal.sensors.first(where: { $0.name == "SSD" }) {
                    Text("SSD temperature \(Int(ssd.celsius.rounded())) °C").font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2)
                }
            }
        }
        .onChange(of: range, initial: true) { _, new in
            graphPlayhead.reset()
            recorded.load([.diskRead, .diskWrite], range: new, store: model.historyStore)
        }
        .onDisappear { recorded.clear(); graphPlayhead.reset() }
    }

    private func total(_ o: OwnerUsage) -> Double {
        (o.diskReadBytesPerSecond.value ?? 0) + (o.diskWriteBytesPerSecond.value ?? 0)
    }

    private func subtitle(_ d: DiskVitals?) -> String {
        guard let d, !d.volumes.isEmpty else { return "" }
        let count = d.volumes.count == 1 ? String(localized: "1 volume") : String(localized: "\(d.volumes.count) volumes")
        return d.bootVolume.map { String(localized: "\(count) · startup disk \(Format.diskBytes($0.totalBytes).text)") } ?? count
    }
}

/// One volume as a glass tank (DESIGN.md 16.3): used space is the liquid, purgeable space a
/// lighter band, the free figure beside the name.
struct VolumeCard: View, Equatable {
    nonisolated let volume: VolumeSpace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    nonisolated static func == (a: VolumeCard, b: VolumeCard) -> Bool { a.volume == b.volume }

    var body: some View {
        let total = Double(max(volume.totalBytes, 1))
        let purgeable = Double(volume.purgeableBytes.value ?? 0)
        let used = max(0, total - Double(volume.availableBytes))
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: volume.isBoot ? "internaldrive" : "externaldrive")
                    .symbolRenderingMode(.hierarchical).foregroundStyle(Tokens.Palette.disk)
                    .font(.system(size: 12, weight: .medium))
                // A long name gives way: it truncates, and the figures beside it stay whole on one line.
                Text(volume.name).font(Tokens.Typography.h3).lineLimit(1).truncationMode(.tail)
                if !volume.isBoot { Chip(text: String(localized: "external"), style: .outline, height: 18) }
                Spacer(minLength: 6)
                // Free now, as `df` reports it; the purgeable estimate is its own legend entry below.
                Text(Format.diskBytes(volume.shownFreeBytes).text).font(Tokens.Typography.h3).monospacedDigit()
                    .fontDesign(Look.current.fontDesign)
                    .lineLimit(1).fixedSize()
                Text("free of \(Format.diskBytes(volume.totalBytes).text)").font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2)
                    .lineLimit(1).fixedSize()
            }
            // The meniscus leans a little differently each time the level changes (space is read
            // every 30 s), so it moves with the liquid and the card does not redraw every second.
            // Still under Reduce Motion.
            GlassTank(used: used / total, purgeable: purgeable / total, color: Tokens.Palette.disk,
                      tilt: reduceMotion ? 0 : sin(Double((volume.availableBytes / 100_000_000) % 64) * 1.3))
            HStack(spacing: 12) {
                legend(String(localized: "Used \(Format.diskBytes(UInt64(used)).text)"), Tokens.Palette.disk)
                if volume.purgeableBytes.isAvailable { legend(String(localized: "Purgeable \(Format.diskBytes(UInt64(purgeable)).text)"), Tokens.Palette.disk.opacity(0.4)) }
                Spacer()
                Text("\(Format.percent(used / total))%").font(Tokens.Typography.smallSemibold).foregroundStyle(Tokens.Palette.text2)
                    .monospacedDigit().fontDesign(Look.current.fontDesign)
            }
        }
        .padding(.vertical, 10).padding(.horizontal, 12)
        .card(radius: 12)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(volume.name): \(Format.volumeFree(volume)), of \(Format.diskBytes(volume.totalBytes).text)")
    }

    private func legend(_ text: String, _ color: Color) -> some View {
        HStack(spacing: 5) { RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 8, height: 8); Text(text) }
            .font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2)
    }
}
