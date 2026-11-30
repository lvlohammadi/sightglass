import Foundation

/// One thing search can find, with at most two actions: the first runs on Return, the second
/// on ⌘Return.
struct SearchItem: Identifiable, Sendable {
    enum Kind: String, Sendable, CaseIterable {
        case action, app, process, container, port, worktree, model, finding

        var label: String {
            switch self {
            case .action: String(localized: "Action")
            case .app: String(localized: "App")
            case .process: String(localized: "Process")
            case .container: String(localized: "Container")
            case .port: String(localized: "Port")
            case .worktree: String(localized: "Worktree")
            case .model: String(localized: "Model")
            case .finding: String(localized: "Finding")
            }
        }

        var symbol: String {
            switch self {
            case .action: "command"
            case .app: "macwindow"
            case .process: "gearshape.2"
            case .container: "shippingbox"
            case .port: "powerplug"
            case .worktree: "arrow.triangle.branch"
            case .model: "square.stack.3d.up"
            case .finding: "lightbulb"
            }
        }
    }

    struct Action: Sendable {
        var title: String
        var run: @MainActor @Sendable () -> Void
    }

    var id: String
    var kind: Kind
    var title: String
    /// Short context: owner, branch, port, state.
    var detail: String
    /// More words that should match but are not shown (bundle path, image, pid).
    var keywords: String = ""
    var actions: [Action]
    /// The app bundle whose icon the row shows; nil keeps the kind's symbol.
    var iconPath: String? = nil
    /// A symbol in place of the kind's, for owners without a bundle (agents, model servers).
    var symbolName: String? = nil
}

/// Ranks items against what was typed. Pure, so it is tested without a window.
///
/// A match needs every typed character, in order, in the title (or in the keywords, which
/// ranks lower). Better: a prefix of the title, then a prefix of a word, then a run of
/// consecutive characters, then a scattered match. Ties keep the order the items came in.
enum SearchIndex {
    static func rank(_ items: [SearchItem], query: String, limit: Int = 30) -> [SearchItem] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return Array(items.filter { $0.kind == .action }.prefix(limit)) }
        let scored = items.enumerated().compactMap { index, item -> (Int, Int, SearchItem)? in
            guard let score = score(item, q) else { return nil }
            return (score, index, item)
        }
        return scored.sorted { $0.0 != $1.0 ? $0.0 > $1.0 : $0.1 < $1.1 }.prefix(limit).map(\.2)
    }

    static func score(_ item: SearchItem, _ q: String) -> Int? {
        if let s = score(text: item.title.lowercased(), q) { return s }
        if let s = score(text: (item.detail + " " + item.keywords).lowercased(), q) { return s / 4 }
        return nil
    }

    /// 1000 for a prefix, 800 for a word prefix, 600 for a substring, else 100 minus gaps.
    static func score(text: String, _ q: String) -> Int? {
        if text.hasPrefix(q) { return 1000 - text.count }
        if let range = text.range(of: q) {
            let before = range.lowerBound == text.startIndex ? nil : text[text.index(before: range.lowerBound)]
            let atWord = before.map { !$0.isLetter && !$0.isNumber } ?? true
            return (atWord ? 800 : 600) - text.count
        }
        var gaps = 0
        var position = text.startIndex
        for character in q {
            guard let found = text[position...].firstIndex(of: character) else { return nil }
            gaps += text.distance(from: position, to: found)
            position = text.index(after: found)
        }
        return max(1, 100 - gaps)
    }
}
