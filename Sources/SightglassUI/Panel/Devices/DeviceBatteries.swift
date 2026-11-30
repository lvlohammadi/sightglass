import Observation
import SightglassEngine
import SwiftUI

/// Bluetooth device batteries for the views that show them. Reads once when the first view
/// appears and then once a minute, only while one is on screen: closed, it costs nothing.
@MainActor @Observable
final class DeviceBatteriesModel {
    static let shared = DeviceBatteriesModel()
    static let interval: Duration = .seconds(60)

    private(set) var devices: [DeviceBattery]?
    private let read: @Sendable () -> [DeviceBattery]
    @ObservationIgnored private var viewers = 0
    @ObservationIgnored private var loop: Task<Void, Never>?

    init(read: @escaping @Sendable () -> [DeviceBattery] = { DemoMode.isOn ? DeviceBatteriesModel.demo : DeviceBatteryReader().read() }) {
        self.read = read
    }

    func activate() {
        viewers += 1
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.refresh()
                try? await Task.sleep(for: Self.interval, tolerance: .seconds(10))
            }
        }
    }

    func deactivate() {
        viewers = max(0, viewers - 1)
        if viewers == 0 { loop?.cancel(); loop = nil }
    }

    var isActive: Bool { loop != nil }

    func refresh() async {
        let read = read
        devices = await Task.detached(priority: .utility) { read() }.value
    }

    nonisolated static let demo: [DeviceBattery] = [
        DeviceBattery(name: "Magic Keyboard", kind: .keyboard, levels: [.init(part: nil, fraction: 0.81)]),
        DeviceBattery(name: "Magic Mouse", kind: .mouse, levels: [.init(part: nil, fraction: 0.14)]),
        DeviceBattery(name: "AirPods Pro", kind: .headphones, levels: [.init(part: "Left", fraction: 1), .init(part: "Right", fraction: 0.96),
                                                                       .init(part: "Case", fraction: 0.52)]),
        DeviceBattery(name: "Studio headphones", kind: .headphones, levels: [], reason: "This device does not report its battery to macOS"),
    ]
}

extension DeviceBattery.Kind {
    var symbol: String {
        switch self {
        case .keyboard: "keyboard"
        case .mouse: "magicmouse"
        case .trackpad: "rectangle.and.hand.point.up.left"
        case .headphones: "headphones"
        case .other: "dot.radiowaves.left.and.right"
        }
    }
}

/// One row per connected device: its name, then each level ("L 100%  R 96%  Case 52%"), or a
/// dash with the reason. Nothing connected says so.
struct DeviceBatteriesView: View {
    var feed: DeviceBatteriesModel = .shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            switch feed.devices {
            case nil:
                Text("Reading…").font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3)
            case let devices? where devices.isEmpty:
                Text("No Bluetooth device with a battery is connected")
                    .font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3)
            case let devices?:
                ForEach(devices) { device in row(device) }
            }
        }
        .onAppear { feed.activate() }
        .onDisappear { feed.deactivate() }
    }

    private func row(_ device: DeviceBattery) -> some View {
        HStack(spacing: 8) {
            Image(systemName: device.kind.symbol).foregroundStyle(Tokens.Palette.text2).frame(width: 18)
            Text(device.name).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 8)
            if device.levels.isEmpty {
                Text(verbatim: "—").foregroundStyle(Tokens.Palette.text3)
                    .help(device.reason ?? "")
                    .accessibilityLabel(Text(device.reason ?? ""))
            } else {
                ForEach(Array(device.levels.enumerated()), id: \.offset) { _, level in
                    HStack(spacing: 3) {
                        if let part = level.part { Text(Self.partLabel(part)).foregroundStyle(Tokens.Palette.text3) }
                        Text("\(Format.percent(level.fraction))%").monospacedDigit()
                            .foregroundStyle(level.fraction < 0.2 ? Tokens.Palette.warn : Tokens.Palette.text1)
                    }
                }
            }
        }
        .font(Tokens.Typography.small)
        .accessibilityElement(children: .combine)
    }

    static func partLabel(_ part: String) -> String {
        switch part {
        case "Left": String(localized: "L", comment: "Left earbud")
        case "Right": String(localized: "R", comment: "Right earbud")
        case "Case": String(localized: "Case", comment: "Earbuds' charging case")
        default: part
        }
    }
}

/// `panel-devices-dark.png` and `-light.png`: the block with sample devices (no reading of this Mac).
final class DeviceBatteriesGallery: GalleryEntries {
    @MainActor private static let sample = DeviceBatteriesModel(read: { DeviceBatteriesModel.demo })

    override class var entries: [GalleryEntry] {
        [GalleryEntry("panel-devices", size: CGSize(width: 340, height: 150), prepare: { _ in await sample.refresh() }) { _ in
            VStack(alignment: .leading, spacing: 6) {
                SectionTitle(String(localized: "Device batteries"))
                DeviceBatteriesView(feed: sample).padding(.horizontal, 4)
            }
            .padding(14)
        }]
    }
}
