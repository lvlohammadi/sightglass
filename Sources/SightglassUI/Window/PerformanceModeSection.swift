import SightglassEngine
import SwiftUI

/// The performance mode: a group like every other Settings section, with what each mode does
/// and costs in a help popover instead of prose under the control.
struct PerformanceModeSection: View {
    @Bindable var settings: AppSettings
    /// The mode in effect, when the power state has stepped it toward Efficient.
    var effective: () -> PerformanceMode?
    @State private var showsHelp = false

    var body: some View {
        SettingsGroup(title: String(localized: "Mode")) {
            AdaptiveRow(String(localized: "Performance mode")) {
                Picker("Performance mode", selection: $settings.performanceMode) {
                    ForEach(PerformanceMode.allCases, id: \.self) { mode in
                        Text(PerformanceModeInfo.title(mode)).tag(mode)
                    }
                }
                .settingsPicker()
                .labelsHidden()
                Button { showsHelp.toggle() } label: { Image(systemName: "info.circle") }
                    .buttonStyle(.borderless)
                    .help(String(localized: "What each mode reads and what it costs"))
                    .accessibilityLabel(Text("About performance modes"))
                    .popover(isPresented: $showsHelp, arrowEdge: .bottom) { help.padding(14).frame(width: 320) }
            }
            if let now = effective(), now != settings.performanceMode {
                Hairline()
                Text("\(PerformanceModeInfo.title(now)) while on battery, in Low Power Mode or under heat")
                    .font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2)
                    .padding(.horizontal, 12).padding(.vertical, 8)
            }
        }
    }

    private var help: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(PerformanceMode.allCases, id: \.self) { mode in
                VStack(alignment: .leading, spacing: 2) {
                    Text(PerformanceModeInfo.title(mode)).font(.headline)
                    Text(PerformanceModeInfo.summary(mode)).fixedSize(horizontal: false, vertical: true)
                    Text(PerformanceModeInfo.cost(mode)).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}
