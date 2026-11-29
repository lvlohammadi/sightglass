import Foundation
import Testing

/// Every string a person sees is in the String Catalog, so a translator sees it too.
@Suite struct LocalisationTests {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static let sources = root.appendingPathComponent("Sources/SightglassUI")
    static let xcstringstool: String? = {
        let find = Process()
        find.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        find.arguments = ["--find", "xcstringstool"]
        let out = Pipe()
        find.standardOutput = out
        find.standardError = FileHandle.nullDevice
        guard (try? find.run()) != nil else { return nil }
        find.waitUntilExit()
        let path = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return find.terminationStatus == 0 && !path.isEmpty ? path : nil
    }()

    /// The exact check: the strings `xcstringstool` extracts from the sources (Text, Button,
    /// Toggle, Label, help, String(localized:) …) are the catalog's. Needs Xcode; skipped with
    /// the Command Line Tools alone.
    @Test(.enabled(if: xcstringstool != nil, "needs Xcode's xcstringstool"))
    func catalogHasEveryExtractedString() throws {
        let check = Process()
        check.executableURL = Self.root.appendingPathComponent("scripts/update-strings.sh")
        check.arguments = ["--check"]
        let err = Pipe()
        check.standardError = err
        check.standardOutput = FileHandle.nullDevice
        try check.run()
        check.waitUntilExit()
        let message = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        #expect(check.terminationStatus == 0, Comment(rawValue: message + "Run scripts/update-strings.sh and commit the catalog."))
    }

    /// The patterns the extractor cannot see: a title returned from a `case`, or passed as a
    /// `title:`/`label:`/… argument, as a bare String literal is shown verbatim and never
    /// reaches the catalog. Wrap it in `String(localized:)`. A literal that is not text for a
    /// person (a key, an identifier) can end its line with `// not-localised`.
    @Test func noUserVisibleBareLiterals() throws {
        var patterns = try [
            #"^\s*case [^:"]+:\s*"[A-Z≈]"#,
            #"\b(title|label|caption|note|heading|text):\s*"[A-Z≈]"#,
            #"\{ self == \.\w+ \? "[A-Z]"#,
        ].map { try NSRegularExpression(pattern: $0, options: [.anchorsMatchLines]) }
        // Fixtures, previews and drawing code with literals that are data, not text.
        let skipped = ["DeveloperPreviewData", "StatusItemRenderer", "StatusItemMetrics", "NetworkFeed.swift",
                       "TimelineModel", "HistoryReceiptSource", "Gallery.swift", "SymbolSheet", "ShellGallery", "SettingsGallery"]
        var found: [String] = []
        let files = FileManager.default.enumerator(at: Self.sources, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" } ?? []
        // Helpers and views that take an unlabelled String label: a literal passed to one is shown verbatim.
        let declaration = try NSRegularExpression(pattern: #"(?:func (\w+)|struct (\w+)[^{]*\{[^}]*?init)\(_ (?:title|label|text|caption|heading|name): String"#,
                                                  options: [.dotMatchesLineSeparators])
        var helpers = Set<String>()
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            for match in declaration.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                for group in 1...2 {
                    if let range = Range(match.range(at: group), in: text) { helpers.insert(String(text[range])) }
                }
            }
        }
        if !helpers.isEmpty {
            patterns.append(try NSRegularExpression(pattern: #"(?<![\w.])("# + helpers.sorted().joined(separator: "|") + #")\("[A-Z≈]"#))
        }
        // A LocalizedStringKey parameter looks localised, but the extractor never sees its literals.
        patterns.append(try NSRegularExpression(pattern: #"(_ \w+|\b\w+): LocalizedStringKey\b"#))
        for file in files where !skipped.contains(where: { file.path.contains($0) }) {
            let lines = try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n")
            for (number, line) in lines.enumerated() where !line.contains("// not-localised") {
                let range = NSRange(line.startIndex..., in: line)
                if patterns.contains(where: { $0.firstMatch(in: line, range: range) != nil }) {
                    found.append("\(file.lastPathComponent):\(number + 1): \(line.trimmingCharacters(in: .whitespaces))")
                }
            }
        }
        #expect(found.isEmpty, Comment(rawValue: "Not localisable:\n" + found.joined(separator: "\n")))
        #expect(files.count > 50)
        #expect(helpers.contains("AdaptiveRow"))
    }
}
