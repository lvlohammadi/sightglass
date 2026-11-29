import Foundation
import Testing
@testable import SightglassAI

@Suite("File reading")
struct FileReadingTests {
    @Test("JSON slice: braces and quotes inside strings do not end the object")
    func slice() throws {
        let doc = #"{"a":{"x":"}"},"cachedUsageUtilization" : {"s":"a \"}\" {","n":{"m":1}},"z":2}"#
        let cut = try #require(JSONSlice.object(after: "\"cachedUsageUtilization\"", in: Data(doc.utf8)))
        #expect(String(decoding: cut, as: UTF8.self) == #"{"s":"a \"}\" {","n":{"m":1}}"#)
        #expect(JSONSlice.object(after: "\"k\"", in: Data(#"{"k":null}"#.utf8)) == nil)
        #expect(JSONSlice.object(after: "\"k\"", in: Data(#"{"k":{"open":"#.utf8)) == nil)
        #expect(JSONSlice.object(after: "\"missing\"", in: Data(doc.utf8)) == nil)
    }

    @Test("The cut-out object decodes to the same limits as the whole file")
    func sliceMatchesFull() throws {
        let data = try Fixture.data("claude-state.json")
        let fast = try #require(try ClaudeCodeAdapter.parseLimits(data))
        struct File: Decodable { var cachedUsageUtilization: ClaudeCodeAdapter.Cached? }
        let full = try #require(try JSONDecoder().decode(File.self, from: data).cachedUsageUtilization.flatMap(ClaudeCodeAdapter.convert))
        #expect(fast.windows == full.windows)
        #expect(fast.fetchedAt == full.fetchedAt)
    }

    @Test("Tree index: new files and growing recent files are seen at once; an old file is seen at the next full pass")
    func treeIndex() throws {
        let home = try TempHome()
        defer { home.cleanup() }
        try home.write("p/a.jsonl", "1\n")
        try home.write("p/old.jsonl", "1\n")
        let old = Date().addingTimeInterval(-30 * 86_400)
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: home.path + "/p/old.jsonl")
        var index = TreeIndex()
        let horizon = Date().addingTimeInterval(-7 * 86_400)
        let t0 = Date()
        #expect(index.find(under: home.path, maxDepth: 2, modifiedSince: horizon, now: t0).map { ($0.path as NSString).lastPathComponent } == ["a.jsonl"])

        try home.append("p/a.jsonl", "2\n")
        let grown = index.find(under: home.path, maxDepth: 2, modifiedSince: horizon, now: t0.addingTimeInterval(1))
        #expect(grown.first?.size == 4)

        try home.write("p/sub/new.jsonl", "1\n")                  // a new folder: its parent changed
        let withNew = index.find(under: home.path, maxDepth: 2, modifiedSince: horizon, now: t0.addingTimeInterval(2))
        #expect(withNew.map { ($0.path as NSString).lastPathComponent } == ["a.jsonl", "new.jsonl"])

        // The old file grows without its folder changing: not seen until the full pass.
        try home.append("p/old.jsonl", "2\n")
        let quiet = index.find(under: home.path, maxDepth: 2, modifiedSince: horizon, now: t0.addingTimeInterval(3))
        #expect(!quiet.contains { $0.path.hasSuffix("old.jsonl") })
        let full = index.find(under: home.path, maxDepth: 2, modifiedSince: horizon, now: t0.addingTimeInterval(700))
        #expect(full.contains { $0.path.hasSuffix("old.jsonl") })
    }

    @Test("Line reader: only complete lines matching the needle, from where it stopped")
    func lineReader() throws {
        let home = try TempHome()
        defer { home.cleanup() }
        let path = try home.write("f.jsonl", "keep 1\nskip\nkeep 2\nkeep 3 partial")
        func found() -> FoundFile {
            var st = stat()
            lstat(path, &st)
            return FoundFile(path: path, size: UInt64(st.st_size), modified: Date(), inode: UInt64(st.st_ino))
        }
        var reader = LineFiles()
        var lines: [String] = []
        let first = reader.readNewLines(found(), containing: Array("keep".utf8), chunkSize: 5) { lines.append(String(decoding: $0, as: UTF8.self)) }
        #expect(first)
        #expect(lines == ["keep 1", "keep 2"])
        lines = []
        try home.append("f.jsonl", "\nkeep 4\n")
        let second = reader.readNewLines(found(), containing: Array("keep".utf8)) { lines.append(String(decoding: $0, as: UTF8.self)) }
        #expect(!second)
        #expect(lines == ["keep 3 partial", "keep 4"])
    }
}
