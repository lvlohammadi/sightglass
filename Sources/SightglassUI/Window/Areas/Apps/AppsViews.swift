import SightglassEngine
import SightglassInsights
import SwiftUI

/// Apps (DESIGN 8.2): the owner table with totals and remainder, an Apps | Processes switch,
/// sort and filter, and an inspector for the selected owner.
struct AppsContent: View {
    @Bindable var vm: AppsViewModel

    var body: some View {
        content.readsOwnerNetwork()
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Segmented(options: AppsViewModel.Mode.allCases.map { ($0, $0.label, true) }, selection: $vm.mode, label: String(localized: "View"))
                    .frame(width: 200)
                SearchField(text: $vm.filter).frame(maxWidth: 260)
                Spacer()
                // While waiting for the first sweep the table says so itself.
                if vm.phase != .loading { AreaPhaseNote(phase: vm.phase) }
            }
            if let owner = vm.pendingQuit {
                ConfirmationCard(confirmation: AppsViewModel.quitConfirmation(owner), onCancel: { vm.pendingQuit = nil }, onConfirm: { vm.confirmQuit() })
                    .frame(maxWidth: 520)
            }
            if let error = vm.lastError { Chip(text: error, style: .crit) }
            // Side by side when the table keeps its name column beside the inspector; otherwise
            // the inspector goes below, so no column is ever squeezed to nothing.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 16) {
                    table.frame(minWidth: OwnerTable.minimumWidth, maxWidth: .infinity, alignment: .topLeading)
                    AppInspector(vm: vm).frame(width: 300)
                }
                VStack(alignment: .leading, spacing: 16) {
                    table.frame(maxWidth: .infinity, alignment: .topLeading)
                    AppInspector(vm: vm).frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    @ViewBuilder private var table: some View {
        switch vm.mode {
        case .apps: OwnerTable(vm: vm)
        case .processes: ProcessTable(vm: vm)
        }
    }
}

/// A clickable column header that sorts by its column.
struct SortHeader: View {
    var title: String
    var column: AppsSort
    @Binding var sort: AppsSort
    var width: CGFloat?
    var body: some View {
        Button { sort = column } label: {
            HStack(spacing: 3) {
                Text(title)
                if sort == column { Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)) }
            }
            .capStyle()
            .foregroundStyle(sort == column ? Tokens.Palette.text1 : Tokens.Palette.text3)
            .frame(width: width, alignment: width == nil ? .leading : .trailing)
        }
        .buttonStyle(.plain)
    }
}

struct OwnerTable: View {
    @Bindable var vm: AppsViewModel
    static let column: CGFloat = 72
    /// The owner column never gets less than this; names truncate in the middle beyond it.
    static let nameMinimum: CGFloat = 150
    /// Name, five figure columns, spacing and padding: the narrowest the table may be. There is no
    /// GPU column: macOS gives no per-app GPU figure, so the GPU total sits in the Total row.
    static let minimumWidth: CGFloat = nameMinimum + 5 * column + 5 * 8 + 2 * Tokens.Space.cardPadH + 12

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                SortHeader(title: String(localized: "Owner"), column: .name, sort: $vm.sort, width: nil)
                    .frame(minWidth: Self.nameMinimum, maxWidth: .infinity, alignment: .leading)
                SortHeader(title: String(localized: "CPU"), column: .cpu, sort: $vm.sort, width: Self.column)
                SortHeader(title: String(localized: "Memory"), column: .memory, sort: $vm.sort, width: Self.column)
                SortHeader(title: String(localized: "Energy"), column: .energy, sort: $vm.sort, width: Self.column)
                SortHeader(title: String(localized: "Disk"), column: .disk, sort: $vm.sort, width: Self.column)
                Text("Network").capStyle().frame(width: Self.column, alignment: .trailing)
            }
            .padding(.bottom, 8)
            Hairline()
            if vm.attribution == nil {
                QuietNote(text: String(localized: "Waiting for the first process sweep…")).padding(.vertical, 12)
            } else {
                let rows = vm.rows
                if rows.isEmpty { QuietNote(text: String(localized: "No owner matches.")).padding(.vertical, 12) }
                LazyVStack(spacing: 0) {
                    ForEach(rows) { row in
                        AppRowView(row: row, selected: vm.selection == row.id).onTapGesture { vm.selection = row.id }
                            .focusRing { vm.selection = row.id }
                    }
                }
                Hairline()
                if let remainder = AppsTable.remainder(vm.attribution) { AppRowView(row: remainder, selected: false, quiet: true) }
                if let total = vm.totalsRow { AppRowView(row: total, selected: false, bold: true) }
            }
        }
        .padding(Tokens.Space.cardPadH)
        .card()
    }
}

struct AppRowView: View {
    var row: AppRow
    var selected: Bool
    var quiet = false
    var bold = false

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                if let owner = row.owner { OwnerIcon(owner: owner, size: 22) }
                VStack(alignment: .leading, spacing: 1) {
                    Text(row.name).font(bold ? Tokens.Typography.bodyMedium : Tokens.Typography.body)
                        .foregroundStyle(quiet ? Tokens.Palette.text2 : Tokens.Palette.text1).lineLimit(1).truncationMode(.middle)
                    Text(row.kind).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3).lineLimit(1)
                }
            }
            .frame(minWidth: OwnerTable.nameMinimum, maxWidth: .infinity, alignment: .leading)
            cell(row.cpu); cell(row.memory); cell(row.energy); cell(row.disk); cell(row.network)
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 6)
        .background(selected ? Tokens.Palette.accent.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: Tokens.Radius.sm))
        .contentShape(Rectangle())
    }

    private func cell(_ shown: Shown) -> some View {
        InlineValue(shown: shown).font(Tokens.Typography.mono).frame(width: OwnerTable.column, alignment: .trailing)
    }
}

struct ProcessTable: View {
    @Bindable var vm: AppsViewModel
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                SortHeader(title: String(localized: "Process"), column: .name, sort: $vm.sort, width: nil)
                    .frame(minWidth: OwnerTable.nameMinimum, maxWidth: .infinity, alignment: .leading)
                Text("Owner").capStyle().frame(width: 150, alignment: .leading)
                SortHeader(title: String(localized: "CPU"), column: .cpu, sort: $vm.sort, width: 70)
                SortHeader(title: String(localized: "Memory"), column: .memory, sort: $vm.sort, width: 80)
                SortHeader(title: String(localized: "Energy"), column: .energy, sort: $vm.sort, width: 70)
            }
            .padding(.bottom, 8)
            Hairline()
            if vm.processes == nil {
                QuietNote(text: String(localized: "Measuring processes over two seconds…")).padding(.vertical, 12)
            } else {
                if vm.processRows.isEmpty { QuietNote(text: String(localized: "No process matches.")).padding(.vertical, 12) }
                LazyVStack(spacing: 0) {
                    ForEach(vm.processRows.prefix(200)) { p in
                        HStack(spacing: 8) {
                            Text(p.name).font(Tokens.Typography.body).lineLimit(1).truncationMode(.middle)
                                .frame(minWidth: OwnerTable.nameMinimum, maxWidth: .infinity, alignment: .leading)
                            Text(p.owner).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2).lineLimit(1).frame(width: 150, alignment: .leading)
                            Text(Format.cpuPercent(p.cpu) + "%").font(Tokens.Typography.mono).frame(width: 70, alignment: .trailing)
                            Text(Format.bytes(p.memory).panel.text).font(Tokens.Typography.mono).frame(width: 80, alignment: .trailing)
                            Text(Format.power(p.energy).text).font(Tokens.Typography.mono).frame(width: 70, alignment: .trailing)
                        }
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                        .onTapGesture { vm.selection = p.ownerKey }
                        .focusRing { vm.selection = p.ownerKey }
                    }
                }
                Text("Window 2 s; processes of other users are not readable without elevated access.")
                    .font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3).padding(.top, 8)
            }
        }
        .padding(Tokens.Space.cardPadH)
        .card()
    }
}

/// The selected owner: four small graphs, its processes, what else it belongs to, its usual
/// range, and actions.
struct AppInspector: View {
    @Bindable var vm: AppsViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let usage = vm.selectedOwner {
                let owner = usage.owner
                HStack(spacing: 10) {
                    OwnerIcon(owner: owner, size: 30)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(owner.name).font(Tokens.Typography.h3).foregroundStyle(Tokens.Palette.text1)
                        Text(usage.kindDescription).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3)
                    }
                }
                if let h = vm.inspector {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                        mini(String(localized: "CPU"), h.cpu, Tokens.Palette.cpu, AppsTable.row(usage).cpu)
                        mini(String(localized: "Memory"), h.memory, Tokens.Palette.memory, AppsTable.row(usage).memory)
                        mini(String(localized: "Energy"), h.energy, Tokens.Palette.power, AppsTable.row(usage).energy)
                        mini(String(localized: "Disk writes"), h.disk, Tokens.Palette.disk, AppsTable.row(usage).disk)
                    }
                    ForEach(h.marks, id: \.self) { Chip(text: $0, style: .warn) }
                    ForEach(h.unclaimed.prefix(1), id: \.self) { Text($0).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3) }
                } else {
                    AreaPhaseNote(phase: vm.inspectorPhase)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Processes").capStyle()
                    let own = (vm.processes ?? []).filter { $0.ownerKey == vm.selection }
                    if own.isEmpty {
                        Text(usage.processCount == 1 ? String(localized: "1 process") : String(localized: "\(usage.processCount) processes") + (usage.topProcessName.isEmpty ? "" : String(localized: " · busiest \(usage.topProcessName)")))
                            .font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2)
                    } else {
                        ForEach(own.prefix(8)) { p in
                            HStack { Text(p.name).lineLimit(1); Spacer(); Text(Format.cpuPercent(p.cpu) + "%").font(Tokens.Typography.mono) }
                                .font(Tokens.Typography.small)
                        }
                    }
                }
                let belongs = AppsTable.belongsTo(owner, in: vm.attribution)
                if !belongs.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Belongs to").capStyle()
                        ForEach(belongs, id: \.self) { Text($0).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2) }
                    }
                }
                if AppsViewModel.runningApp(owner) != nil {
                    Button("Quit \(owner.name)…") { vm.pendingQuit = owner }
                }
            } else {
                QuietNote(text: String(localized: "Select an owner."))
            }
        }
        .padding(Tokens.Space.cardPadH)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .card()
    }

    private func mini(_ title: String, _ values: [Double?], _ color: Color, _ now: Shown) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack { Text(title).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3); Spacer(); InlineValue(shown: now).font(Tokens.Typography.small) }
            if values.allSatisfy({ $0 == nil }) {
                Text("—").font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3).frame(height: 34)
            } else {
                Sparkline(values: values, color: color, ceiling: nil, slots: 60, lineWidth: 1.2, showsNewest: false).frame(height: 34)
            }
        }
    }
}
