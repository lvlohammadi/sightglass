import SightglassEngine
import SightglassPackages
import SwiftUI

/// Packages area (DESIGN 8.2): summary by language with any running install, package managers
/// and shared caches, dependency folders with selection, toolchains, suggestion switches.
struct PackagesArea: View {
    var model: AppModel
    @State private var vm: PackagesViewModel

    init(model: AppModel, feed: (any PackagesFeed)? = nil) {
        self.model = model
        _vm = State(initialValue: PackagesViewModel(feed: feed ?? PackagesFeeds.live))
    }

    var body: some View {
        PackagesAreaContent(vm: vm, padded: false)
            .onAppear { vm.activate() }
            .onDisappear { vm.deactivate() }
    }
}

@MainActor enum PackagesFeeds {
    static let live: any PackagesFeed = DemoMode.isOn ? PreviewPackagesFeed(DemoFixtures.packagesUpdate(now: Date())) : LivePackagesFeed()
}

struct PackagesAreaContent: View {
    @Bindable var vm: PackagesViewModel
    var updates: AppUpdatesStore = .shared
    /// The main window pads its content itself; a render of this view alone keeps the margin.
    var padded = true
    @AppStorage("packages.suggest.unused") private var suggestUnused = true
    @AppStorage("packages.suggest.oldToolchains") private var suggestToolchains = true

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text("Packages and toolchains").font(Tokens.Typography.h2).foregroundStyle(Tokens.Palette.text1)
                Spacer()
                Button("Refresh") { vm.refresh() }.disabled(vm.phase == .loading)
            }
            if !vm.pending.isEmpty {
                ConfirmationCard(confirmation: .of(vm.pending, uninstalls: vm.pendingUninstalls), onCancel: { vm.pending = [] }, onConfirm: { Task { await vm.confirm() } })
                    .frame(maxWidth: 620)
            }
            ForEach(vm.results, id: \.self) { Text($0).font(Tokens.Typography.spec).foregroundStyle(Tokens.Palette.text2) }
            AppUpdatesSection(store: updates)
            switch vm.phase {
            case .loading: QuietNote(text: String(localized: "Measuring caches, dependency folders and toolchains…"))
            case .unavailable(let reason): QuietNote(text: reason)
            case .ready, .stale:
                if let u = vm.update {
                    summary(u)
                    caches(u)
                    folders(u)
                    toolchains(u)
                    suggestions(u)
                }
            }
        }
        .padding(padded ? Tokens.Space.windowPad : 0)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    // MARK: Summary

    private func summary(_ u: PackagesUpdate) -> some View {
        let parts = PackagesRows.languageParts(u.summaries)
        let total = parts.reduce(0) { $0 + $1.bytes }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                ValueText.mid(Shown(text: Format.diskBytes(total).value, unit: Format.diskBytes(total).unit))
                Text("in caches, dependency folders and toolchains").font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2)
                Spacer()
                ForEach(u.jobs, id: \.pid) { job in Chip(text: "\(job.commandLine) · \(DeveloperRows.folderName(job.workingDirectory))", style: .accent, live: true) }
            }
            GeometryReader { proxy in
                HStack(spacing: 2) {
                    ForEach(Array(parts.enumerated()), id: \.offset) { i, part in
                        RoundedRectangle(cornerRadius: 3).fill(PackagesRows.color(i, of: parts.count))
                            .frame(width: max(2, proxy.size.width * CGFloat(part.bytes) / CGFloat(max(total, 1)) - 2))
                    }
                }
            }
            .frame(height: 14)
            .accessibilityLabel(parts.map { "\($0.name) \(Format.diskBytes($0.bytes).text)" }.joined(separator: ", "))
            FlowRows(spacing: 14) {
                ForEach(Array(parts.enumerated()), id: \.offset) { i, part in
                    HStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 2).fill(PackagesRows.color(i, of: parts.count)).frame(width: 8, height: 8)
                        Text(part.name).foregroundStyle(Tokens.Palette.text2)
                        Text(Format.diskBytes(part.bytes).text).foregroundStyle(Tokens.Palette.text1).monospacedDigit()
                    }
                    .font(Tokens.Typography.small).fixedSize()
                }
            }
        }
        .padding(14).card(radius: Tokens.Radius.md)
    }

    // MARK: Caches

    private func caches(_ u: PackagesUpdate) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionTitle(String(localized: "Package managers and shared caches"))
            if u.caches.isEmpty && u.tools.isEmpty { EmptyLine(text: String(localized: "No package managers found.")) }
            VStack(spacing: 0) {
                ForEach(u.tools) { t in
                    HStack(spacing: 10) {
                        Text(t.name).font(Tokens.Typography.bodyMedium).lineLimit(1).truncationMode(.tail).frame(width: 110, alignment: .leading)
                        InlineValue(shown: Shown.from(t.version) { $0.version }).frame(width: 80, alignment: .leading)
                        Text(t.ecosystem.displayName).foregroundStyle(Tokens.Palette.text3)
                        Spacer()
                        Text(DeveloperRows.shortPath(t.executablePath)).font(Tokens.Typography.spec).foregroundStyle(Tokens.Palette.text3)
                            .lineLimit(1).truncationMode(.middle)
                    }
                    .font(Tokens.Typography.small).padding(.horizontal, 10).padding(.vertical, 5)
                    Hairline()
                }
                ForEach(u.caches) { c in
                    HStack(spacing: 10) {
                        Toggle("", isOn: binding(c.id, in: \.selectedCaches)).labelsHidden().toggleStyle(.visibleCheckbox)
                            .disabled(c.cleanCommand == nil).help(c.noCommandReason ?? c.cleanCommand?.effect ?? "")
                        VStack(alignment: .leading, spacing: 0) {
                            Text(c.name).font(Tokens.Typography.bodyMedium).lineLimit(1).truncationMode(.tail)
                            Text(DeveloperRows.shortPath(c.path)).font(Tokens.Typography.spec).foregroundStyle(Tokens.Palette.text3).lineLimit(1).truncationMode(.middle)
                        }
                        .layoutPriority(1)
                        Spacer()
                        // Empty when there is no command; the disabled checkbox's help says why.
                        Text(c.cleanCommand.map { PackagesRows.tilde($0.displayString) } ?? "").font(Tokens.Typography.spec).foregroundStyle(Tokens.Palette.text3)
                            .lineLimit(1).truncationMode(.middle)
                        InlineValue(shown: PackagesRows.size(c.size)).frame(width: 80, alignment: .trailing)
                    }
                    .font(Tokens.Typography.small).padding(.horizontal, 10).padding(.vertical, 5)
                    Hairline()
                }
            }
            .card(radius: 12)
        }
    }

    // MARK: Folders

    private func folders(_ u: PackagesUpdate) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionTitle(title: String(localized: "Dependency folders")) {
                if vm.selectedBytes > 0 || !vm.selectedFolders.isEmpty || !vm.selectedCaches.isEmpty || !vm.selectedToolchains.isEmpty {
                    Button("Clean selected (\(Format.diskBytes(vm.selectedBytes).text))…") { vm.reviewSelection() }
                }
            }
            if u.folders.isEmpty { EmptyLine(text: String(localized: "No dependency folders under the scanned folders.")) } else {
                // Linked is a column only when some folder shares files with a store outside it.
                let linked = PackagesRows.anyLinked(u.folders)
                let head: [(String, CGFloat?, Alignment)] = [("", 20, .leading), (String(localized: "FOLDER"), nil, .leading), (String(localized: "OWN"), 80, .trailing)]
                let link: [(String, CGFloat?, Alignment)] = linked ? [(String(localized: "LINKED"), 80, .trailing)] : []
                let tail: [(String, CGFloat?, Alignment)] = [(String(localized: "LAST USED"), 90, .trailing), (String(localized: "REBUILD"), 110, .trailing)]
                TableHeader(columns: head + link + tail)
                VStack(spacing: 0) {
                    ForEach(u.folders) { f in
                        HStack(spacing: 10) {
                            Toggle("", isOn: binding(f.path, in: \.selectedFolders)).labelsHidden().toggleStyle(.visibleCheckbox)
                                .disabled(!(f.rebuildSource?.canRebuild ?? false)).frame(width: 20)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(DeveloperRows.folderName(f.projectPath) + " / " + DeveloperRows.folderName(f.path)).font(Tokens.Typography.bodyMedium)
                                    .lineLimit(1).truncationMode(.tail)
                                Text(DeveloperRows.shortPath(f.path)).font(Tokens.Typography.spec).foregroundStyle(Tokens.Palette.text3).lineLimit(1).truncationMode(.middle)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            InlineValue(shown: PackagesRows.own(f.size)).frame(width: 80, alignment: .trailing)
                            if linked { InlineValue(shown: PackagesRows.linked(f.size), color: Tokens.Palette.text2).frame(width: 80, alignment: .trailing) }
                            InlineValue(shown: PackagesRows.lastUsed(f.lastUsed)).frame(width: 90, alignment: .trailing)
                            Text(f.rebuildSource?.rebuildHint ?? "—").font(Tokens.Typography.spec).foregroundStyle(Tokens.Palette.text3)
                                .frame(width: 110, alignment: .trailing)
                        }
                        .font(Tokens.Typography.small).monospacedDigit()
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        Hairline()
                    }
                }
                .card(radius: 12)
            }
        }
    }

    // MARK: Toolchains

    private func toolchains(_ u: PackagesUpdate) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionTitle(title: String(localized: "Toolchains")) {
                if !vm.selectedToolchains.isEmpty {
                    Button("Uninstall selected…") { vm.reviewSelection() }
                }
            }
            if u.toolchains.isEmpty { EmptyLine(text: String(localized: "No version-managed toolchains found.")) }
            VStack(spacing: 0) {
                ForEach(u.toolchains) { t in
                    HStack(spacing: 10) {
                        // Offered only through the manager's own command, and never for the default.
                        Toggle("", isOn: binding(t.id, in: \.selectedToolchains)).labelsHidden().toggleStyle(.visibleCheckbox)
                            .disabled(t.uninstallCommand == nil || t.isDefault)
                            .help(t.isDefault ? String(localized: "The default toolchain is not offered for removal")
                                  : t.uninstallCommand?.effect ?? String(localized: "\(t.managerID) has no uninstall command Sightglass can run"))
                        Text("\(t.runtime) \(t.version.version)").font(Tokens.Typography.bodyMedium).lineLimit(1).truncationMode(.tail)
                            .frame(width: 160, alignment: .leading)
                        Text(t.managerID).foregroundStyle(Tokens.Palette.text3).lineLimit(1)
                        if t.isDefault { Chip(text: String(localized: "default"), style: .outline) }
                        Spacer()
                        Text(t.uninstallCommand.map { PackagesRows.tilde($0.displayString) } ?? "").font(Tokens.Typography.spec).foregroundStyle(Tokens.Palette.text3)
                            .lineLimit(1).truncationMode(.middle)
                        InlineValue(shown: PackagesRows.lastUsed(t.lastUsed)).lineLimit(1).frame(width: 140, alignment: .trailing)
                        InlineValue(shown: PackagesRows.size(t.size)).frame(width: 80, alignment: .trailing)
                    }
                    .font(Tokens.Typography.small).padding(.horizontal, 10).padding(.vertical, 5)
                    Hairline()
                }
            }
            .card(radius: 12)
        }
    }

    // MARK: Suggestions

    private func suggestions(_ u: PackagesUpdate) -> some View {
        let found = PackagesRows.suggestions(u, unusedDays: suggestUnused ? 90 : nil, oldToolchains: suggestToolchains)
        return VStack(alignment: .leading, spacing: 6) {
            SectionTitle(String(localized: "Suggestions"))
            Toggle("Dependency folders unused for 90 days", isOn: $suggestUnused)
            Toggle("Toolchains unused for 90 days, not the default", isOn: $suggestToolchains)
            ForEach(found, id: \.self) { Text($0).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2) }
        }
        .font(Tokens.Typography.small)
        .toggleStyle(.visibleCheckbox)
    }

    private func binding(_ id: String, in keyPath: ReferenceWritableKeyPath<PackagesViewModel, Set<String>>) -> Binding<Bool> {
        Binding(get: { vm[keyPath: keyPath].contains(id) },
                set: { on in if on { vm[keyPath: keyPath].insert(id) } else { vm[keyPath: keyPath].remove(id) } })
    }
}
