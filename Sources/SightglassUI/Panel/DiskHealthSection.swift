import Observation
import SightglassEngine
import SwiftUI

/// The internal drive's health log for the Disk panel. Read when the section appears and every
/// ten minutes while it is on screen; the figures change over days.
@MainActor @Observable
final class DiskHealthModel {
    static let shared = DiskHealthModel()
    private(set) var health: Reading<DiskHealth>?
    private let read: @Sendable () -> Reading<DiskHealth>
    @ObservationIgnored private var viewers = 0
    @ObservationIgnored private var loop: Task<Void, Never>?

    init(read: @escaping @Sendable () -> Reading<DiskHealth> = { DiskHealthReader.read() }) { self.read = read }

    func activate() {
        viewers += 1
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let read = self.read
                self.health = await Task.detached(priority: .utility) { read() }.value
                try? await Task.sleep(for: .seconds(600), tolerance: .seconds(60))
            }
        }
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
                if case .measured(let h)? = feed.health {
                    Chip(text: h.isHealthy ? String(localized: "Healthy") : String(localized: "Check the drive"),
                         style: h.isHealthy ? .ok : .crit, height: 17)
                }
            }
            switch feed.health {
            case nil:
                QuietNote(text: String(localized: "Reading the drive's health log…"))
            case .unavailable(let reason)?:
                QuietNote(text: reason)
            case .estimated(let h)?, .measured(let h)?:
                VStack(spacing: 4) {
                    ForEach(h.criticalWarnings, id: \.self) { warning in
                        Label(warning, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Tokens.Palette.crit)
                            .font(Tokens.Typography.small).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    KeyValueRow(key: String(localized: "Wear"), value: Shown(text: Format.percent(h.wearFraction), unit: "%"),
                                note: String(localized: "of rated endurance"))
                        .help(String(localized: "The drive's own estimate of how much of its rated write endurance is used. It can pass 100%; the drive keeps working."))
                    KeyValueRow(key: String(localized: "Spare"), value: Shown(text: Format.percent(h.spareFraction), unit: "%"),
                                note: String(localized: "warns below \(Format.percent(h.spareThresholdFraction))%"))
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
        .onAppear { feed.activate() }
        .onDisappear { feed.deactivate() }
    }
}

/// `panel-disk-health-dark.png` and `-light.png`: the section with this Mac's own drive.
final class DiskHealthGallery: GalleryEntries {
    @MainActor private static let live = DiskHealthModel()

    override class var entries: [GalleryEntry] {
        [GalleryEntry("panel-disk-health", size: CGSize(width: 340, height: 290), prepare: { _ in
            live.activate()
            try? await Task.sleep(for: .seconds(1))
        }) { _ in
            DiskHealthSection(feed: live).padding(14)
        }]
    }
}
