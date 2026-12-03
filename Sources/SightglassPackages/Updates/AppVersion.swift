import Foundation

/// Compares version strings the way people and Mac updaters mean them, not as numbers.
///
/// A version is split into numbers and words ("2.10.1b3" → 2, 10, 1, b, 3). Numbers compare by
/// value, so 2.10 is newer than 2.9. Words that mark a pre-release (dev, alpha, a, beta, b, pre,
/// preview, rc) sort below the release they lead to, so 1.0 beta 2 is older than 1.0. A single "a"
/// or "b" marks one only when a number follows it (1.2b3); 1.2b is a revision of 1.2, and newer. Missing
/// trailing parts count as zero, so 1.0 and 1.0.0 are equal. A version that carries a build after a
/// comma or in parentheses (Homebrew's "1.2.3,456", "1.2 (456)") compares the build only when the
/// versions before it are equal.
public enum AppVersion {
    enum Token: Equatable {
        case number(Int)
        case word(String)
    }

    /// Pre-release words, lowest first. Any other word ranks as a release marker equal to nothing.
    static let preRelease = ["dev", "nightly", "alpha", "a", "beta", "b", "pre", "preview", "rc"]

    /// Strings that mean "no real version": a comparison with them has no answer.
    static let unknowable: Set<String> = ["latest", "unknown", "none", ""]

    /// `orderedAscending` when `a` is older than `b`, `orderedDescending` when newer, `orderedSame`
    /// when equal. Nil when either side is not a version ("latest", empty).
    public static func compare(_ a: String, _ b: String) -> ComparisonResult? {
        let (aMain, aBuild) = split(a)
        let (bMain, bBuild) = split(b)
        guard !unknowable.contains(aMain.lowercased()), !unknowable.contains(bMain.lowercased()) else { return nil }
        let main = compareTokens(tokens(aMain), tokens(bMain))
        if main != .orderedSame { return main }
        guard let aBuild, let bBuild else { return .orderedSame }
        return compareTokens(tokens(aBuild), tokens(bBuild))
    }

    /// True only when `candidate` is certainly newer than `installed`. Equal, older and incomparable are all false,
    /// so a downgrade is never reported as an update.
    public static func isNewer(_ candidate: String, than installed: String) -> Bool {
        compare(candidate, installed) == .orderedDescending
    }

    /// The version and an optional build: "1.2.3,456" and "1.2.3 (456)" → ("1.2.3", "456").
    static func split(_ raw: String) -> (String, String?) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let comma = text.firstIndex(of: ",") {
            return (String(text[..<comma]).trimmingCharacters(in: .whitespaces),
                    String(text[text.index(after: comma)...]).trimmingCharacters(in: .whitespaces))
        }
        if text.hasSuffix(")"), let open = text.lastIndex(of: "(") {
            let build = text[text.index(after: open)..<text.index(before: text.endIndex)]
            return (String(text[..<open]).trimmingCharacters(in: .whitespaces), String(build))
        }
        return (text, nil)
    }

    static func tokens(_ text: String) -> [Token] {
        var out: [Token] = []
        var digits = ""
        var letters = ""
        func flush() {
            if !digits.isEmpty { out.append(.number(Int(digits.prefix(18)) ?? Int.max)); digits = "" }
            if !letters.isEmpty { out.append(.word(letters.lowercased())); letters = "" }
        }
        // A leading "v" ("v2.1") is not part of the version.
        var body = Substring(text)
        if let first = body.first, first == "v" || first == "V", body.dropFirst().first?.isNumber == true { body = body.dropFirst() }
        for ch in body {
            if ch.isASCII, ch.isNumber {
                if !letters.isEmpty { flush() }
                digits.append(ch)
            } else if ch.isLetter {
                if !digits.isEmpty { flush() }
                letters.append(ch)
            } else {
                flush()
            }
        }
        flush()
        return out
    }

    static func rank(_ word: String) -> Int? { preRelease.firstIndex(of: word) }

    /// The pre-release rank of the word at `index`; nil when it is not a pre-release word. A single
    /// "a" or "b" is alpha or beta only with a number after it ("1.2b3"): "1.2b" is a revision letter.
    static func rank(_ tokens: [Token], at index: Int) -> Int? {
        guard index < tokens.count, case .word(let word) = tokens[index] else { return nil }
        if word == "a" || word == "b" {
            guard index + 1 < tokens.count, case .number = tokens[index + 1] else { return nil }
        }
        return rank(word)
    }

    static func compareTokens(_ a: [Token], _ b: [Token]) -> ComparisonResult {
        let count = max(a.count, b.count)
        for i in 0..<count {
            let x = i < a.count ? a[i] : nil
            let y = i < b.count ? b[i] : nil
            switch (x, y) {
            case (.number(let m)?, .number(let n)?):
                if m != n { return m < n ? .orderedAscending : .orderedDescending }
            case (.word(let m)?, .word(let n)?):
                // The ranks are compared for equal words too: "b" is a beta in 1.2b3 and a revision in 1.2b.
                switch (rank(a, at: i), rank(b, at: i)) {
                case (let r?, let s?): if r != s { return r < s ? .orderedAscending : .orderedDescending }
                case (_?, nil): return .orderedAscending   // a pre-release word is older than any other word
                case (nil, _?): return .orderedDescending
                case (nil, nil): if m != n { return m < n ? .orderedAscending : .orderedDescending }
                }
            case (.number?, .word(let w)?):
                // 1.0.1 against 1.0.beta: the number is newer; against a non-pre-release word, too.
                _ = w
                return .orderedDescending
            case (.word?, .number?):
                return .orderedAscending
            case (.number(let n)?, nil):
                if n != 0 { return .orderedDescending }
            case (nil, .number(let n)?):
                if n != 0 { return .orderedAscending }
            case (.word?, nil):
                // 1.0beta against 1.0: the pre-release is older; any other suffix ("1.0a" as a revision) is newer.
                return rank(a, at: i) != nil ? .orderedAscending : .orderedDescending
            case (nil, .word?):
                return rank(b, at: i) != nil ? .orderedDescending : .orderedAscending
            case (nil, nil):
                return .orderedSame
            }
        }
        return .orderedSame
    }
}
