import SightglassEngine
import SwiftUI

/// The performance mode picker, shown under the menu bar settings. Each mode states what it
/// costs, as measured with the method in docs/overhead.md.
struct PerformanceModeSection: View {
    @Bindable var settings: AppSettings
    /// The mode in effect, when the power state has stepped it toward Efficient.
    var effective: () -> PerformanceMode?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Performance").font(Tokens.Typography.h2)
            Picker("Mode", selection: $settings.performanceMode) {
                ForEach(PerformanceMode.allCases, id: \.self) { mode in
                    Text(PerformanceModeInfo.title(mode)).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            Text(PerformanceModeInfo.summary(settings.performanceMode))
                .font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2)
                .fixedSize(horizontal: false, vertical: true)
            Text(PerformanceModeInfo.cost(settings.performanceMode))
                .font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3)
            if let now = effective(), now != settings.performanceMode {
                Text("\(PerformanceModeInfo.title(now)) while on battery, in Low Power Mode or under heat")
                    .font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text2)
            }
        }
    }
}
