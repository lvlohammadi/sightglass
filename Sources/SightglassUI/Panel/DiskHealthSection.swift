import Observation
import SightglassEngine
import SwiftUI

/// Every drive's health log for the Disk panel: internal drives, then attached external ones. Read when the section appears and every
/// ten minutes while it is on screen; the figures change over days.
@MainActor @Observable
final class DiskHealthModel {
    /// The app's drives; in demo mode an invented internal drive, never this Mac's own.
    static let shared = DemoMode.isOn ? DiskHealthModel(read: { DemoMode.drives }) : DiskHealthModel()
    private(set) var drives: [DriveHealth]?
    private let read: @Sendable () -> [DriveHealth]
    @ObservationIgnored private var viewers = 0
    @ObservationIgnored private var loop: Task<Void, Never>?

    init(read: @escaping @Sendable () -> [DriveHealth] = { DiskHealthReader.readAll() }) { self.read = read }

    /// Healthy when every drive that could be read is; nil when none could.
    var allHealthy: Bool? {
        let read = (drives ?? []).compactMap(\.health.value)
        return read.isEmpty ? nil : read.allSatisfy(\.isHealthy)
    }

    func activate() {
        viewers += 1
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let read = self.read
                self.drives = await Task.detached(priority: .utility) { read() }.value
                try? await Task.sleep(for: .seconds(600), tolerance: .seconds(60))
            }
        }
    }

    /// Reads once now and waits for it, so a render draws the log and not its loading line.
    func loadOnce() async {
        let read = self.read
        drives = await Task.detached(priority: .utility) { read() }.value
    }

    func deactivate() {
        viewers = max(0, viewers - 1)
        if viewers == 0 { loop?.cancel(); loop = nil }
    }
}

/// Wear, spare, temperature, hours, written; warnings in their own words.
struct DiskHealthSection: View {
    var feed: DiskHealthModel = .shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionTitle(title: String(localized: "Drive health")) {
                if let healthy = feed.allHealthy {
                    Chip(text: healthy ? String(localized: "Healthy") : String(localized: "Check the drive"),
                         style: healthy ? .ok : .crit, height: 17)
                }
            }
            switch feed.drives {
            case nil:
                QuietNote(text: String(localized: "Reading the drive's health log…"))
            case let drives? where drives.isEmpty:
                QuietNote(text: String(localized: "macOS did not list the internal drive"))
            case let drives?:
                ForEach(drives) { drive in
                    VStack(alignment: .leading, spacing: 4) {
                        if drives.count > 1 {
                            Text(drive.isInternal ? String(localized: "\(drive.name) · internal") : String(localized: "\(drive.name) · external"))
                                .font(Tokens.Typography.small).foregroundStyle(.secondary)
                        }
                        DriveHealthRows(health: drive.health)
                    }
                }
            }
        }
        .onAppear { feed.activate() }
        .onDisappear { feed.deactivate() }
    }
}

/// One drive's figures, or the reason they cannot be read.
struct DriveHealthRows: View {
    var health: Reading<DiskHealth>

    var body: some View {
        switch health {
        case .unavailable(let reason):
            QuietNote(text: reason)
        case .estimated(let h), .measured(let h):
            VStack(spacing: 4) {
                ForEach(h.criticalWarnings, id: \.self) { warning in
                    Label(warning, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Tokens.Palette.crit)
                        .font(Tokens.Typography.small).frame(maxWidth: .infinity, alignment: .leading)
                }
                KeyValueRow(key: String(localized: "Wear"), value: Shown(text: Format.percent(h.wearFraction), unit: "%"),
                            note: String(localized: "of rated endurance"))
                    .help(String(localized: "The drive's own estimate of how much of its rated write endurance is used. It can pass 100%; the drive keeps working."))
                KeyValueRow(key: String(localized: "Spare"), value: Shown(text: Format.percent(h.spareFraction), unit: "%"),
                            note: String(localized: "drive's limit \(Format.percent(h.spareThresholdFraction))%"))
                    .help(String(localized: "Spare blocks the drive keeps to replace worn ones, and the level at which the drive itself raises a warning. The limit is the drive's own NVMe threshold: many drives use about 10%, Apple's internal drives report 99%, so they warn as soon as any spare is used."))
                KeyValueRow(key: String(localized: "Temperature"),
                            value: h.temperatureCelsius.map { Shown(text: String(Int($0.rounded())), unit: "°C") }
                                ?? .dash(String(localized: "The drive did not report a temperature")))
                KeyValueRow(key: String(localized: "Powered on"), value: Shown(text: Format.grouped(Int(clamping: h.powerOnHours)), unit: "h"),
                            note: String(localized: "\(Format.grouped(Int(clamping: h.powerCycles))) starts"))
                KeyValueRow(key: String(localized: "Written"), value: Shown(text: Format.diskBytes(h.bytesWritten).value, unit: Format.diskBytes(h.bytesWritten).unit),
                            note: String(localized: "read \(Format.diskBytes(h.bytesRead).text)"))
                KeyValueRow(key: String(localized: "Unsafe shutdowns"), value: Shown(text: Format.grouped(Int(clamping: h.unsafeShutdowns))))
                KeyValueRow(key: String(localized: "Media errors"), value: Shown(text: Format.grouped(Int(clamping: h.mediaErrors))))
            }
            .font(Tokens.Typography.small)
            .padding(.horizontal, 4)
            .help(h.model.map { String(localized: "\($0), as the drive reports it") } ?? "")
        }
    }
}

/// `panel-disk-health-dark.png` and `-light.png`: the section with the app's drives (demo data under `--demo`).
final class DiskHealthGallery: GalleryEntries {
    @MainActor private static var shared: DiskHealthModel { .shared }

    override class var entries: [GalleryEntry] {
        [GalleryEntry("panel-disk-health", prepare: { _ in
            await shared.loadOnce()
        }) { _ in
            DiskHealthSection(feed: shared).padding(14).frame(width: 340)
        }]
    }
}
