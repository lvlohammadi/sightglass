import SwiftUI

/// Settings › Developer: which sections the Developer panel lists, in which order and how many
/// rows of each; how worktrees are ordered; and when a worktree or a waiting agent is marked.
struct DeveloperSettingsView: View {
    @Bindable var settings: AppSettings

    var body: some View {
        let styles = settings.appearance
        let entries = settings.developer.panelEntries(base: styles.sections(.developer))
        VStack(alignment: .leading, spacing: 18) {
            SettingsGroup(title: String(localized: "Panel sections")) {
                ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                    if index > 0 { Hairline() }
                    DeveloperSectionRow(settings: settings, styles: styles, entry: entry,
                                        isFirst: index == 0, isLast: index == entries.count - 1)
                }
            }
            SettingsGroup(title: String(localized: "Worktrees")) {
                AdaptiveRow(String(localized: "Order")) {
                    Picker("Worktree order", selection: $settings.developer.worktreeOrder) {
                        ForEach(WorktreeOrder.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .settingsPicker().labelsHidden()
                }
                .help("Repository: by repository, the main worktree first. Activity: worktrees with something running first, then those with changes.")
                Hairline()
                AdaptiveRow(String(localized: "Hide clean worktrees in the panel")) {
                    Toggle("Hide clean worktrees in the panel", isOn: $settings.developer.hidesCleanWorktrees)
                        .toggleStyle(.switch).controlSize(.small).labelsHidden()
                }
                .help("Worktrees with no changes and nothing running are left out of the panel and counted in one row. The window and a search still list them.")
                Hairline()
                AdaptiveRow(String(localized: "Stale after")) {
                    Picker("Stale after", selection: $settings.developer.staleWorktreeDays) {
                        ForEach(DeveloperSettings.staleWorktreeDayChoices, id: \.self) { Text("\($0) days").tag($0) }
                    }
                    .settingsPicker().labelsHidden()
                }
                .help("A clean, idle worktree whose last commit is older than this is marked stale.")
            }
            SettingsGroup(title: String(localized: "Agents")) {
                AdaptiveRow(String(localized: "Waiting needs attention after")) {
                    Picker("Waiting needs attention after", selection: $settings.developer.agentWaitingMinutes) {
                        ForEach(DeveloperSettings.agentWaitingMinuteChoices, id: \.self) { Text("\($0) min").tag($0) }
                    }
                    .settingsPicker().labelsHidden()
                }
                .help("An agent session that has been waiting for you longer than this is marked in the panel and the window. Nothing is notified.")
            }
        }
    }
}

/// One of the panel's sections: shown or hidden, its rows before "N more", and its place.
private struct DeveloperSectionRow: View {
    @Bindable var settings: AppSettings
    var styles: StyleSettings
    var entry: DeveloperSettings.SectionEntry
    var isFirst: Bool
    var isLast: Bool

    var body: some View {
        let title = entry.section.title
        HStack(spacing: 8) {
            Toggle(title, isOn: Binding(get: { entry.shown }, set: { shown in setShown(shown) }))
                .toggleStyle(.visibleCheckbox)
            Spacer(minLength: 8)
            Picker(String(localized: "Rows of \(title)"),
                   selection: Binding(get: { settings.developer.rowLimit(entry.section) },
                                      set: { limit in settings.developer.setRowLimit(entry.section, limit) })) {
                ForEach(DeveloperSettings.rowLimitChoices, id: \.self) { limit in
                    Text(limit == 0 ? String(localized: "All") : String(limit)).tag(limit)
                }
            }
            .pickerStyle(.menu).labelsHidden().fixedSize()
            .disabled(!entry.shown)
            .help("Rows shown in the panel before “N more”")
            Button { move(-1) } label: { Image(systemName: "chevron.up") }
                .disabled(isFirst)
                .accessibilityLabel(String(localized: "Move \(title) up"))
                .help(String(localized: "Move \(title) up"))
            Button { move(1) } label: { Image(systemName: "chevron.down") }
                .disabled(isLast)
                .accessibilityLabel(String(localized: "Move \(title) down"))
                .help(String(localized: "Move \(title) down"))
        }
        .buttonStyle(.plain).controlSize(.small).font(Tokens.Typography.small)
        .padding(.horizontal, 12).padding(.vertical, 6)
    }

    private func setShown(_ shown: Bool) {
        var developer = settings.developer
        var base = styles.sections(.developer)
        developer.setShown(entry.section, shown, base: &base)
        store(developer, base)
    }

    private func move(_ offset: Int) {
        var developer = settings.developer
        var base = styles.sections(.developer)
        developer.move(entry.section, by: offset, base: &base)
        store(developer, base)
    }

    /// Builds and tests are kept with the Developer settings; the other four sections stay in
    /// the module panels' own store, so Settings › Menu bar › Module panels shows the same.
    private func store(_ developer: DeveloperSettings, _ base: PanelSections) {
        if developer != settings.developer { settings.developer = developer }
        if base != styles.sections(.developer) { styles.sections[.developer] = base }
    }
}
