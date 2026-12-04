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
                        Text(rule.enabled ? AlertText.backtest(vm.backtests[rule.id]) : String(localized: "off"))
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
                        word(String(localized: "is"))
                        HStack {
                            Picker("", selection: Binding(get: { draft.comparison }, set: { vm.draft?.comparison = $0 })) {
                                Text("above").tag(AlertComparison.above); Text("below").tag(AlertComparison.below)
                            }
                            .labelsHidden().frame(width: 90)
                            TextField("", value: $vm.draftThreshold, format: .number).textFieldStyle(.roundedBorder).frame(width: 80)
                            Text(target.unit).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3).fixedSize()
                        }
                    }
                    GridRow {
                        word(String(localized: "for at least"))
                        Stepper(AlertText.duration(draft.duration), value: Binding(get: { draft.duration / 60 }, set: { vm.draft?.duration = max(1, $0) * 60 }), in: 1...240)
                    }
                    if AlertEditor.needsNetworkRecording(draft.subject), !HistorySettings.shared.recordNetworkInBackground {
                        GridRow {
                            word("")
                            Text("Sees only minutes while a Network view is open. Turn on Record network usage in the background in Settings › History.")
                                .font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    GridRow {
                        word(String(localized: "Then"))
                        Text("notify, and mark it on the Timeline").font(Tokens.Typography.body).foregroundStyle(Tokens.Palette.text2)
                    }
                    GridRow {
                        word(String(localized: "But not"))
                        // The two time fields always show; dimmed and inactive until the box is ticked.
                        let quiet = draft.quietHours ?? QuietHours(from: (22, 0), to: (7, 0))
                        HStack(spacing: 8) {
                            Toggle("between", isOn: Binding(get: { draft.quietHours != nil }, set: {
                                vm.draft?.quietHours = $0 ? quiet : nil
                            }))
                            .toggleStyle(.visibleCheckbox)
                            Group {
                                QuietTimeField(label: String(localized: "Quiet from"), minute: quiet.startMinute) { vm.draft?.quietHours?.startMinute = $0 }
                                Text("and").font(Tokens.Typography.body).foregroundStyle(Tokens.Palette.text2)
                                QuietTimeField(label: String(localized: "Quiet until"), minute: quiet.endMinute) { vm.draft?.quietHours?.endMinute = $0 }
                            }
                            .disabled(draft.quietHours == nil)
                            .opacity(draft.quietHours == nil ? 0.5 : 1)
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
extension AlertEditor {
    /// Per-app network rules read the background network recording.
    static func needsNetworkRecording(_ subject: AlertSubject) -> Bool {
        if case .owner(_, let measure) = subject { return measure == .networkIn || measure == .networkOut }
        return false
    }
}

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
                        Text(firing.map { $0.time.areaClock } ?? String(localized: "now")).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3)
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

/// An hour-and-minute field for one end of the quiet hours, as a minute of the local day.
struct QuietTimeField: View {
    var label: String
    var minute: Int
    var set: (Int) -> Void

    var body: some View {
        DatePicker(label, selection: Binding(get: { QuietTimeField.date(minute) }, set: { set(QuietTimeField.minute($0)) }),
                   displayedComponents: .hourAndMinute)
            .labelsHidden()
            .datePickerStyle(.field)
            .fixedSize()
            .accessibilityLabel(label)
    }

    /// Today at `minute` past midnight, in the current calendar.
    static func date(_ minute: Int, calendar: Calendar = .current, now: Date = Date()) -> Date {
        calendar.date(bySettingHour: minute / 60 % 24, minute: minute % 60, second: 0, of: now) ?? now
    }

    /// The minute of the day `date` shows.
    static func minute(_ date: Date, calendar: Calendar = .current) -> Int {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }
}
