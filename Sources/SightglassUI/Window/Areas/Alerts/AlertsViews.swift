import SightglassEngine
import SightglassInsights
import SwiftUI

/// Alerts (DESIGN 8.2): the rule list, a sentence-style editor, the 7-day replay line and the
/// notification preview.
struct AlertsContent: View {
    @Bindable var vm: AlertsViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Button("New rule") { vm.newRule() }
                Spacer()
                AreaPhaseNote(phase: vm.phase)
            }
            HStack(alignment: .top, spacing: 16) {
                AlertRuleList(vm: vm).frame(maxWidth: .infinity, alignment: .topLeading)
                VStack(spacing: 16) {
                    if vm.draft != nil { AlertEditor(vm: vm) } else { AreaSection(title: String(localized: "Editor")) { QuietNote(text: String(localized: "Select a rule or add one.")) } }
                }
                .frame(width: 440)
            }
        }
        .padding(Tokens.Space.windowPad)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

struct AlertRuleList: View {
    var vm: AlertsViewModel
    var body: some View {
        AreaSection(title: String(localized: "Rules"), trailing: "\(vm.rules.count)") {
            if vm.rules.isEmpty { QuietNote(text: String(localized: "No rules.")) }
            if vm.rules.contains(where: \.enabled) { PermissionPrompt(kind: .notifications, center: .shared) }
            ForEach(vm.rules) { rule in
                HStack(alignment: .top, spacing: 10) {
                    Toggle("", isOn: Binding(get: { rule.enabled }, set: { vm.setEnabled(rule.id, $0) }))
                        .systemSwitch().controlSize(.mini).labelsHidden()
                    VStack(alignment: .leading, spacing: 3) {
                        Text(rule.name).font(Tokens.Typography.bodyMedium).foregroundStyle(Tokens.Palette.text1)
                        Text(AlertText.sentence(rule, target: vm.target(of: rule))).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(rule.enabled ? AlertText.backtest(vm.backtests[rule.id]) : "off")
                            .font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3)
                    }
                    Spacer()
                }
                .padding(8)
                .background(vm.selection == rule.id ? Tokens.Palette.accent.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: Tokens.Radius.sm))
                .contentShape(Rectangle())
                .onTapGesture { vm.edit(rule) }
                .focusRing { vm.edit(rule) }
            }
        }
    }
}

/// When … of … is … for at least …; Then …; But not ….
struct AlertEditor: View {
    @Bindable var vm: AlertsViewModel

    var body: some View {
        if let draft = vm.draft {
            let target = vm.target(of: draft)
            AreaSection(title: String(localized: "Editor")) {
                TextField("Name", text: Binding(get: { vm.draft?.name ?? "" }, set: { vm.draft?.name = $0 }))
                    .textFieldStyle(.roundedBorder)
                Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 10) {
                    GridRow {
                        word(String(localized: "When"))
                        Picker("", selection: Binding(get: { target.id }, set: { id in
                            if let t = vm.targets.first(where: { $0.id == id }) { vm.setTarget(t) }
                        })) {
                            ForEach(vm.targets) { Text($0.title).tag($0.id) }
                            if !vm.targets.contains(where: { $0.id == target.id }) { Text(target.title).tag(target.id) }
                        }
                        .labelsHidden()
                    }
                    GridRow {
                        word("is")
                        HStack {
                            Picker("", selection: Binding(get: { draft.comparison }, set: { vm.draft?.comparison = $0 })) {
                                Text("above").tag(AlertComparison.above); Text("below").tag(AlertComparison.below)
                            }
                            .labelsHidden().frame(width: 90)
                            TextField("", value: $vm.draftThreshold, format: .number).textFieldStyle(.roundedBorder).frame(width: 80)
                            Text(target.unit).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3)
                        }
                    }
                    GridRow {
                        word("for at least")
                        Stepper(AlertText.duration(draft.duration), value: Binding(get: { draft.duration / 60 }, set: { vm.draft?.duration = max(1, $0) * 60 }), in: 1...240)
                    }
                    GridRow {
                        word(String(localized: "Then"))
                        Text("notify, and mark it on the Timeline").font(Tokens.Typography.body).foregroundStyle(Tokens.Palette.text2)
                    }
                    GridRow {
                        word(String(localized: "But not"))
                        HStack {
                            Toggle("between", isOn: Binding(get: { draft.quietHours != nil }, set: {
                                vm.draft?.quietHours = $0 ? QuietHours(from: (22, 0), to: (7, 0)) : nil
                            }))
                            .toggleStyle(.visibleCheckbox)
                            if let q = draft.quietHours {
                                Text("\(AlertText.clock(q.startMinute))–\(AlertText.clock(q.endMinute))").font(Tokens.Typography.mono)
                                Stepper("", value: Binding(get: { q.startMinute / 60 }, set: { vm.draft?.quietHours?.startMinute = (($0 % 24) + 24) % 24 * 60 }))
                                    .labelsHidden()
                                Stepper("", value: Binding(get: { q.endMinute / 60 }, set: { vm.draft?.quietHours?.endMinute = (($0 % 24) + 24) % 24 * 60 }))
                                    .labelsHidden()
                            }
                        }
                    }
                    GridRow {
                        word(String(localized: "At most every"))
                        Stepper(AlertText.duration(draft.minimumInterval),
                                value: Binding(get: { draft.minimumInterval / 900 }, set: { vm.draft?.minimumInterval = max(1, $0) * 900 }), in: 1...96)
                    }
                }
                Text(AlertText.backtest(vm.backtests[draft.id])).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2)
                HStack {
                    Button("Delete", role: .destructive) { vm.delete(draft.id) }
                    Spacer()
                    Button("Save and replay") { Task { await vm.save() } }.keyboardShortcut(.defaultAction)
                }
            }
            NotificationPreview(rule: draft, firing: vm.backtests[draft.id]?.firings.last)
        }
    }

    private func word(_ text: String) -> some View {
        Text(text).font(Tokens.Typography.smallSemibold).foregroundStyle(Tokens.Palette.text3).gridColumnAlignment(.trailing)
    }
}

/// How the notification will look: the last replayed firing's numbers, or the rule itself.
struct NotificationPreview: View {
    var rule: AlertRule
    var firing: AlertFiring?
    var body: some View {
        let text = AlertText.notification(rule, firing: firing)
        AreaSection(title: String(localized: "Notification preview")) {
            HStack(alignment: .top, spacing: 10) {
                GlyphView(size: 28)
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text("Sightglass").font(Tokens.Typography.smallSemibold).foregroundStyle(Tokens.Palette.text2)
                        Spacer()
                        Text(firing.map { $0.time.areaClock } ?? "now").font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3)
                    }
                    Text(text.title).font(Tokens.Typography.bodyMedium).foregroundStyle(Tokens.Palette.text1)
                    Text(text.body).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(10)
            .background(Tokens.Palette.card2, in: RoundedRectangle(cornerRadius: Tokens.Radius.md))
        }
    }
}
