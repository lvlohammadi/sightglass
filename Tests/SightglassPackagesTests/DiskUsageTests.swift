import Darwin
import Foundation
import SightglassEngine
import Testing
@testable import SightglassPackages

@Suite("Size accounting matches du")
struct DiskUsageTests {
    @Test("A plain tree equals du -sk")
    func plainTree() {
        let f = Fixture()
        f.file("a/one", bytes: 10_000)
        f.file("a/b/two", bytes: 70_000)
        f.file("a/b/c/three", bytes: 1)
        f.file("a/empty", bytes: 0)
        let m = DiskUsage.measure(f.path("a"))
        #expect(m.complete)
        #expect(m.files == 4)
        #expect(m.directories == 3)
        expectMatchesDu(f.path("a"))
        #expect(m.logicalBytes >= 80_001)
    }

    @Test("Hard links inside one folder count once")
    func hardLinksInside() {
        let f = Fixture()
        f.file("a/original", bytes: 50_000)
        f.hardLink("a/original", "a/sub/second")
        f.hardLink("a/original", "a/sub/deeper/third")
        let m = DiskUsage.measure(f.path("a"))
        #expect(m.linked.count == 1)
        #expect(m.linked[0].linksInRoot == 3)
        #expect(m.linked[0].isWhollyInside)
        #expect(m.duplicateLinks == 2)
        #expect(m.files == 1)
        expectMatchesDu(f.path("a"))
        let report = SizeReport(m)
        #expect(report.hardLinkedOutsideBytes == 0)
        #expect(report.exclusiveBytes.value == report.allocatedBytes)
    }

    @Test("Hard links across folders: standalone and combined both equal du")
    func hardLinksAcross() {
        let f = Fixture()
        f.file("store/pkg/index.js", bytes: 40_000)
        f.file("store/pkg/other.js", bytes: 8_000)
        f.hardLink("store/pkg/index.js", "project/node_modules/pkg/index.js")
        f.file("project/node_modules/own.js", bytes: 12_000)
        let store = DiskUsage.measure(f.path("store"))
        let project = DiskUsage.measure(f.path("project/node_modules"))
        expectMatchesDu(f.path("store"))
        expectMatchesDu(f.path("project/node_modules"))

        let report = SizeReport(project)
        #expect(report.hardLinkedOutsideBytes > 0)
        #expect(report.exclusiveBytes.value.map { $0 < report.allocatedBytes } == true)

        let combined = CombinedUsage([store, project])
        expectCombinedMatchesDu([f.path("store"), f.path("project/node_modules")])
        #expect(combined.parts[1].sharedWithRoots[f.path("store")] == project.linked[0].blocks * 512)
        // Order matters for who claims the file first, not for the total.
        #expect(CombinedUsage([project, store]).kilobytes == combined.kilobytes)
    }

    @Test("Symbolic links are counted as links, never followed, in or out of the root")
    func symlinks() {
        let f = Fixture()
        f.file("outside/big", bytes: 300_000)
        f.file("a/inside", bytes: 4_000)
        f.symlink(f.path("outside"), "a/to-outside-dir")
        f.symlink(f.path("outside/big"), "a/to-outside-file")
        f.symlink("inside", "a/to-inside")
        f.symlink("/nonexistent/target", "a/dangling")
        let m = DiskUsage.measure(f.path("a"))
        #expect(m.symlinks == 4)
        #expect(m.files == 1)
        #expect(m.allocatedBlocks * 512 < 300_000)
        expectMatchesDu(f.path("a"))

        // A root that is itself a link is measured as the link, as du does without -H.
        f.symlink(f.path("outside"), "link-root")
        let root = DiskUsage.measure(f.path("link-root"))
        #expect(root.symlinks == 1)
        expectMatchesDu(f.path("link-root"))
    }

    @Test("Sparse files count allocated blocks, not their length")
    func sparseFiles() {
        let f = Fixture()
        f.dir("a")
        f.sparse("a/hole", size: 64 * 1024 * 1024)
        let m = DiskUsage.measure(f.path("a"))
        #expect(m.logicalBytes >= 64 * 1024 * 1024)
        #expect(m.allocatedBlocks * 512 < 1024 * 1024)
        expectMatchesDu(f.path("a"))
    }

    @Test("Folders that cannot be read are reported and not counted, as du does")
    func permissionDenied() {
        let f = Fixture()
        f.file("a/readable", bytes: 9_000)
        f.file("a/locked/hidden", bytes: 90_000)
        chmod(f.path("a/locked"), 0)
        defer { chmod(f.path("a/locked"), 0o755) }
        let m = DiskUsage.measure(f.path("a"))
        #expect(m.unreadableCount == 1)
        #expect(m.unreadableSamples == [f.path("a/locked")])
        #expect(m.allocatedBlocks * 512 < 90_000)
        expectMatchesDu(f.path("a"))
        #expect(SizeReport(m).method.contains("unreadable"))
    }

    @Test("A missing root is reported, not counted as zero silently")
    func missingRoot() {
        let f = Fixture()
        let m = DiskUsage.measure(f.path("nope"))
        #expect(m.unreadableCount == 1)
        #expect(m.allocatedBlocks == 0)
    }

    @Test("APFS clones: allocated equals du, exclusive excludes the shared blocks")
    func clones() {
        let f = Fixture()
        f.file("store/blob", bytes: 256 * 1024)
        f.clone("store/blob", "project/node_modules/blob")
        f.file("project/node_modules/mine", bytes: 32 * 1024)
        let m = DiskUsage.measure(f.path("project/node_modules"))
        expectMatchesDu(f.path("project/node_modules"))
        let report = SizeReport(m)
        // On APFS (the temporary folder is on the boot volume) the clone shares all its blocks.
        if m.privateSizeUnreadable == 0 {
            #expect(m.clonedFiles == 1)
            #expect(report.cloneSharedBytes.value.map { $0 >= 256 * 1024 } == true)
            #expect(report.exclusiveBytes.value.map { $0 < 64 * 1024 } == true)
            #expect(report.exclusiveBytes.isEstimated == false)
        }
    }

    @Test("Cancelling stops the walk and marks it incomplete")
    func cancellation() {
        let f = Fixture()
        for i in 0..<2_000 { f.file("a/d\(i % 20)/f\(i)", bytes: 1) }
        let flag = ScanCancellation()
        flag.cancel()
        let m = DiskUsage.measure(f.path("a"), cancellation: flag)
        #expect(!m.complete)
        #expect(m.entriesVisited < 2_100)
        #expect(!SizeReport(m).complete)
        #expect(SizeReport(m).exclusiveBytes.isEstimated)
    }

    @Test("A folder changing during the walk: the walk finishes and a rescan equals du")
    func changingDuringScan() async {
        let f = Fixture()
        for i in 0..<3_000 { f.file("a/d\(i % 30)/f\(i)", bytes: 100) }
        let writer = Task.detached {
            for i in 0..<400 {
                f.file("a/d\(i % 30)/new\(i)", bytes: 5_000)
                if i % 3 == 0 { f.remove("a/d\(i % 30)/f\(i)") }
            }
        }
        let during = DiskUsage.measure(f.path("a"))
        await writer.value
        #expect(during.complete)
        _ = DiskUsage.measure(f.path("a"))
        expectMatchesDu(f.path("a"))
        // Files removed mid-walk may vanish between listing and stat; that is reported, never invented.
        #expect(during.unreadableCount <= 400)
    }

    @Test("Nested roots are left out of the combined total")
    func nestedRoots() {
        let f = Fixture()
        f.file("a/b/file", bytes: 20_000)
        let outer = DiskUsage.measure(f.path("a"))
        let inner = DiskUsage.measure(f.path("a/b"))
        let combined = CombinedUsage([outer, inner])
        #expect(combined.parts[1].skippedAsNested)
        #expect(combined.parts[0].newBytes == outer.allocatedBlocks * 512)
        expectMatchesDu(f.path("a"))
    }

    @Test("A root given twice is counted once, not left out as nested in itself")
    func duplicateRoots() {
        var a = RootMeasurement(path: "/tmp/sample/a")
        a.singleBlocks = 40
        var b = RootMeasurement(path: "/tmp/sample/b")
        b.singleBlocks = 10
        let combined = CombinedUsage([a, b, a])
        #expect(combined.parts.map(\.path) == ["/tmp/sample/a", "/tmp/sample/b"])
        #expect(combined.parts.allSatisfy { !$0.skippedAsNested })
        #expect(combined.allocatedBytes == 50 * 512)
        #expect(combined.kilobytes == 25)
        #expect(CombinedUsage([a, a]) == CombinedUsage([a]))
    }
}

@Suite("Scan roots, cache and invalidation")
struct ScanTests {
    @Test("Roots: / is refused, files are refused, links resolve")
    func roots() throws {
        let f = Fixture()
        f.file("file", bytes: 1)
        f.dir("real")
        f.symlink(f.path("real"), "alias")
        #expect(throws: RootRefusal.fileSystemRoot) { try ScanRoots.validate("/") }
        #expect(throws: RootRefusal.notADirectory(f.path("file"))) { try ScanRoots.validate(f.path("file")) }
        #expect(throws: RootRefusal.missing(f.path("nothing"))) { try ScanRoots.validate(f.path("nothing")) }
        #expect(try ScanRoots.validate(f.path("alias")) == f.path("real"))
        #expect(ScanRoots.isInside("/a/b", "/a"))
        #expect(!ScanRoots.isInside("/ab", "/a"))
        #expect(ScanRoots.removingNested(["/a/b", "/a", "/c"]) == ["/a", "/c"])
    }

    @Test("An unchanged root is reused; adding a file invalidates it")
    func cacheReuseAndInvalidation() async {
        let f = Fixture()
        f.file("p/node_modules/x/index.js", bytes: 3_000)
        let scanner = SizeScanner(useEventLog: false)
        let first = await scanner.measure([f.path("p/node_modules")])
        #expect(first.metrics.rootsWalked == 1)
        let second = await scanner.measure([f.path("p/node_modules")])
        #expect(second.metrics.rootsReused == 1)
        #expect(second.metrics.rootsWalked == 0)
        #expect(second.measurements == first.measurements)

        f.file("p/node_modules/y/index.js", bytes: 3_000)
        let third = await scanner.measure([f.path("p/node_modules")])
        #expect(third.metrics.rootsWalked == 1)
        #expect(third.measurements[0].allocatedBlocks > first.measurements[0].allocatedBlocks)
        expectMatchesDu(f.path("p/node_modules"))
    }

    @Test("A deep change the fingerprint cannot see is caught by the event log")
    func eventLogInvalidation() async throws {
        let f = Fixture()
        f.file("p/node_modules/pkg/lib/deep.js", bytes: 1_000)
        let scanner = SizeScanner(useEventLog: true)
        _ = await scanner.measure([f.path("p/node_modules")])
        // Grow a file in place: no entry is added at the top, so the fingerprint stays the same.
        let handle = try #require(FileHandle(forWritingAtPath: f.path("p/node_modules/pkg/lib/deep.js")))
        handle.seekToEndOfFile()
        var more = [UInt8](repeating: 0, count: 200_000)
        arc4random_buf(&more, more.count)
        handle.write(Data(more))
        try handle.close()
        #expect(RootFingerprint.take(f.path("p/node_modules")) == (await scanner.cache).entries[f.path("p/node_modules")]?.fingerprint)

        // The event log is written asynchronously; give it a few tries. It must be readable and name the change:
        // an unreadable log also forces a rescan, which would make this test pass for the wrong reason.
        let since = try #require(await scanner.cache.entries[f.path("p/node_modules")]?.eventID)
        var seen = FileEventChanges(available: false, changedPaths: [], mustRescanPaths: [], everythingChanged: false)
        for _ in 0..<10 {
            seen = FileEventHistory.changes(since: since, under: [f.path("p/node_modules")])
            if seen.available, !seen.changedPaths.isEmpty { break }
            try await Task.sleep(for: .milliseconds(500))
        }
        #expect(seen.available)
        #expect(!seen.everythingChanged)
        #expect(seen.changedPaths.contains { ScanRoots.isInside($0.hasSuffix("/") ? String($0.dropLast()) : $0, f.path("p/node_modules")) })
        var walked = 0
        for _ in 0..<10 {
            let again = await scanner.measure([f.path("p/node_modules")])
            walked = again.metrics.rootsWalked
            if walked == 1 {
                expectMatchesDu(f.path("p/node_modules"))
                break
            }
            try await Task.sleep(for: .milliseconds(500))
        }
        #expect(walked == 1)
    }

    @Test("With the event log on, an untouched root is still reused")
    func eventLogReuse() async throws {
        let f = Fixture()
        f.file("q/node_modules/a.js", bytes: 2_000)
        let scanner = SizeScanner(useEventLog: true)
        _ = await scanner.measure([f.path("q/node_modules")])
        // Let the creation events from building the fixture settle into the log before the stored id.
        try await Task.sleep(for: .seconds(1))
        await scanner.invalidate(f.path("q/node_modules"))
        _ = await scanner.measure([f.path("q/node_modules")])
        let again = await scanner.measure([f.path("q/node_modules")])
        #expect(again.metrics.rootsReused == 1)
        #expect(again.validation == "fingerprint and file-system event log")
    }

    @Test("A reuse moves the entry's event id forward, so replays stay short")
    func eventIDAdvances() async throws {
        let f = Fixture()
        f.file("r/node_modules/a.js", bytes: 2_000)
        // The fixture's own creation events can reach the log after the first walk stores its
        // id; then the replay sees a change inside the root and rightly refuses to reuse it.
        try await Task.sleep(for: .seconds(1))
        let scanner = SizeScanner(useEventLog: true)
        _ = await scanner.measure([f.path("r/node_modules")])
        let first = try #require(await scanner.cache.entries[f.path("r/node_modules")]?.eventID)
        // Make sure the log has moved past the first walk's id.
        f.file("elsewhere/touch", bytes: 10)
        try await Task.sleep(for: .seconds(1))
        let again = await scanner.measure([f.path("r/node_modules")])
        #expect(again.metrics.rootsReused == 1)
        let second = try #require(await scanner.cache.entries[f.path("r/node_modules")]?.eventID)
        #expect(second > first)
    }

    @Test("Explicit invalidation drops a root and everything inside it")
    func explicitInvalidation() async {
        let f = Fixture()
        f.file("p/a/x", bytes: 10)
        f.file("p/b/x", bytes: 10)
        let scanner = SizeScanner(useEventLog: false)
        _ = await scanner.measure([f.path("p/a"), f.path("p/b")])
        await scanner.invalidate(f.path("p"))
        let again = await scanner.measure([f.path("p/a"), f.path("p/b")])
        #expect(again.metrics.rootsWalked == 2)
    }

    @Test("The cache survives a save and load")
    func cacheRoundTrip() async throws {
        let f = Fixture()
        f.file("p/x", bytes: 5_000)
        let scanner = SizeScanner(useEventLog: false)
        _ = await scanner.measure([f.path("p")])
        let url = URL(fileURLWithPath: f.path("cache.plist"))
        try await scanner.cache.save(to: url)
        let loaded = ScanCache.load(from: url)
        #expect(loaded == (await scanner.cache))
        let reused = await SizeScanner(cache: loaded, useEventLog: false).measure([f.path("p")])
        #expect(reused.metrics.rootsReused == 1)
    }

    @Test("Measuring again (--refresh) walks what is asked for and keeps the saved entries of everything else")
    func refreshKeepsOtherEntries() async {
        let f = Fixture()
        f.file("deps/x", bytes: 5_000)
        f.file("cache/y", bytes: 7_000)
        let first = SizeScanner(useEventLog: false)
        _ = await first.measure([f.path("deps"), f.path("cache")])
        let saved = await first.cache
        #expect(saved.entries.count == 2)

        let refreshing = SizeScanner(cache: saved, useEventLog: false, reuseSaved: false)
        let again = await refreshing.measure([f.path("deps")])
        #expect(again.metrics.rootsWalked == 1)
        #expect(again.metrics.rootsReused == 0)
        #expect(again.reused.isEmpty)
        let after = await refreshing.cache
        #expect(after.entries[f.path("cache")] == saved.entries[f.path("cache")])
        #expect(after.entries[f.path("deps")] != nil)
    }

    @Test("Refused roots are reported and not walked")
    func refusedRoots() async {
        let result = await SizeScanner(useEventLog: false).measure(["/", "/definitely/not/here"])
        #expect(result.measurements.isEmpty)
        #expect(result.refused["/"] == .fileSystemRoot)
        #expect(result.refused.count == 2)
    }

    @Test("Cancelling the task stops the scan and caches nothing")
    func taskCancellation() async {
        let f = Fixture()
        for i in 0..<300 { f.file("p/d\(i % 30)/f\(i)", bytes: 1) }
        let scanner = SizeScanner(useEventLog: false)
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await scanner.measure([f.path("p")])
        }
        let result = await task.value
        #expect(result.measurements.isEmpty)
        #expect(await scanner.cache.entries.isEmpty)
    }
}
