import SwiftUI

/// Which menu bar items show, their order, and what the combined item shows.
struct SettingsView: View {
    @Bindable var settings: AppSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Menu bar").font(Tokens.Typography.h2)
                Text("Every module can have its own item and full panel. Items appear left to right in this order. Hold ⌘ and drag an item in the menu bar to move it there too.")
                    .font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: 0) {
                ForEach(Array(settings.items.enumerated()), id: \.element.id) { index, item in
                    HStack(spacing: 10) {
                        Image(systemName: item.module.symbol).foregroundStyle(item.module.color).frame(width: 20)
                        Text(item.module.settingsTitle)
                        Spacer()
                        Button { settings.move(item.module, by: -1) } label: { Image(systemName: "chevron.up") }
                            .buttonStyle(.borderless).disabled(index == 0)
                            .accessibilityLabel("Move \(item.module.settingsTitle) left")
                        Button { settings.move(item.module, by: 1) } label: { Image(systemName: "chevron.down") }
                            .buttonStyle(.borderless).disabled(index == settings.items.count - 1)
                            .accessibilityLabel("Move \(item.module.settingsTitle) right")
                        Toggle("", isOn: Binding(get: { item.enabled }, set: { settings.setEnabled(item.module, $0) }))
                            .toggleStyle(.switch).labelsHidden()
                            .accessibilityLabel("Show \(item.module.settingsTitle) in the menu bar")
                    }
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    if index < settings.items.count - 1 { Hairline() }
                }
            }
            .card()

            VStack(alignment: .leading, spacing: 8) {
                Text("Combined item").font(Tokens.Typography.h3)
                Toggle("Glyph only, for a crowded menu bar", isOn: $settings.glyphOnly)
                HStack {
                    ForEach(0..<3, id: \.self) { column in
                        Picker("Column \(column + 1)", selection: Binding(
                            get: { settings.combinedValues[column] },
                            set: { settings.combinedValues[column] = $0 })) {
                            ForEach(CombinedValue.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                        .labelsHidden()
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("CPU per app").font(Tokens.Typography.h3)
                Picker("CPU per app", selection: $settings.cpuScale) {
                    ForEach(CPUScale.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .labelsHidden()
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Menu bar refresh").font(Tokens.Typography.h3)
                Picker("Menu bar refresh", selection: $settings.menuBarRefresh) {
                    Text("Every second").tag(1.0)
                    Text("Every 2 seconds").tag(2.0)
                    Text("Every 5 seconds").tag(5.0)
                }
                .pickerStyle(.segmented).labelsHidden()
                Text("macOS 27 spends about 1% of one core redrawing a menu bar item once a second. Panels always update every second; recording is not affected.")
                    .font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Privacy").font(Tokens.Typography.h3)
                Text("Sightglass makes no network connections. Nothing leaves this Mac.")
                    .font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2)
            }
        }
        .padding(20)
        .frame(width: 440)
    }
}
