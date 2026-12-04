import AppKit
import Foundation
import Observation
import SightglassEngine
import SwiftUI

/// A selected stretch or a receipt as plain data: what the image draws and the JSON holds.
struct ShareMoment: Sendable, Equatable, Codable {
    struct Point: Sendable, Equatable, Codable {
        var start: Date
        var seconds: Double
        /// Share of all cores, 0...1.
        var average: Double
        var minimum: Double
        var maximum: Double
    }

    struct OwnerLine: Sendable, Equatable, Codable {
        /// Nil when names are hidden.
        var name: String?
        var share: Double
        var coreSeconds: Double
    }

    struct Figure: Sendable, Equatable, Codable {
        var label: String
        var text: String
        var unit: String
        var estimated: Bool
    }

    var title: String
    var start: Date
    var end: Date
    var cpu: [Point]
    var owners: [OwnerLine]
    var figures: [Figure]
    var gaps: [DateInterval]

    /// The same moment with owner names left out (ranks stay).
    func hidingNames() -> ShareMoment {
        var copy = self
        copy.owners = owners.map { OwnerLine(name: nil, share: $0.share, coreSeconds: $0.coreSeconds) }
        return copy
    }

    func json() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }
}

protocol ShareSource: Sendable {
    /// The moment for a range; nil when nothing was recorded in it.
    func moment(for range: DateInterval) async throws -> ShareMoment?
}

/// Builds a moment and writes it, as an image or JSON, only where the user chooses.
/// Nothing is uploaded.
@MainActor @Observable
final class ShareMomentModel {
    enum Phase: Equatable { case idle, loading, ready, noHistory, unavailable(String) }
    enum Format: String, CaseIterable, Sendable { case image = "png", json = "json" }

    let range: DateInterval
    var hideNames = false
    private(set) var phase: Phase = .idle
    private(set) var moment: ShareMoment?
    @ObservationIgnored private let source: (any ShareSource)?

    init(range: DateInterval, source: any ShareSource) {
        self.range = range
        self.source = source
    }

    /// A model over a moment already built (a receipt).
    init(moment: ShareMoment) {
        self.range = DateInterval(start: moment.start, end: moment.end)
        self.source = nil
        self.moment = moment
        self.phase = .ready
    }

    func load() async {
        guard let source, phase != .loading else { return }
        phase = .loading
        do {
            moment = try await source.moment(for: range)
            phase = moment == nil ? .noHistory : .ready
        } catch {
            phase = .unavailable((error as? LocalizedError)?.errorDescription ?? String(describing: error))
        }
    }

    /// What will be written, after the names option.
    var shown: ShareMoment? { hideNames ? moment?.hidingNames() : moment }

    /// The file's bytes.
    func data(_ format: Format, scheme: ColorScheme = .light) throws -> Data {
        guard let moment = shown else { throw StoreError.unavailable(String(localized: "Nothing to export")) }
        switch format {
        case .json: return try moment.json()
        case .image:
            guard let png = Self.png(moment, scheme: scheme) else { throw StoreError.unavailable(String(localized: "The image could not be drawn")) }
            return png
        }
    }

    static func png(_ moment: ShareMoment, scheme: ColorScheme) -> Data? {
        let renderer = ImageRenderer(content: ShareCard(moment: moment).environment(\.colorScheme, scheme))
        renderer.scale = 2
        guard let image = renderer.cgImage else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }

    /// Asks where to save, then writes there. Returns the place written, or nil if cancelled.
    @discardableResult
    func export(_ format: Format) throws -> URL? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Sightglass \(Self.fileStamp.string(from: range.start)).\(format.rawValue)"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        try data(format, scheme: NSApp?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .dark : .light)
            .write(to: url, options: .atomic)
        return url
    }

    static let fileStamp: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH.mm"
        return f
    }()
}
