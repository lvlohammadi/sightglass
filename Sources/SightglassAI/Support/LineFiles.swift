import Darwin
import Foundation

/// One file found by `LineFiles.find`.
struct FoundFile: Sendable, Equatable {
    var path: String
    var size: UInt64
    var modified: Date
    var inode: UInt64
}

/// Finds append-only JSON Lines logs and reads only what was added since the last read.
///
/// Claude Code and Codex append one JSON object per line to their logs and never rewrite
/// earlier lines. So after the first read of a file only the bytes past the last complete
/// line are read again; a poll of unchanged logs is one `stat` per file and no reading.
/// A file that shrank or was replaced (another inode) is read again from the start.
struct LineFiles: Sendable {
    private struct State: Sendable {
        var inode: UInt64
        /// Byte offset just past the last complete line consumed.
        var offset: UInt64
    }

    private var states: [String: State] = [:]

    /// Files tracked; for tests and the bounded-memory check.
    var trackedCount: Int { states.count }

    /// Regular files ending in `suffix` under `root`, at most `maxDepth` folders down,
    /// modified at or after `modifiedSince`. Symbolic links are not followed.
    static func find(under root: String, suffix: String = ".jsonl", maxDepth: Int, modifiedSince: Date?) -> [FoundFile] {
        var found: [FoundFile] = []
        func walk(_ dir: String, depth: Int) {
            guard let handle = opendir(dir) else { return }
            defer { closedir(handle) }
            while let entry = readdir(handle) {
                let name = withUnsafeBytes(of: entry.pointee.d_name) { raw in
                    String(decoding: raw.prefix(Int(entry.pointee.d_namlen)), as: UTF8.self)
                }
                if name == "." || name == ".." { continue }
                let path = dir + "/" + name
                switch Int32(entry.pointee.d_type) {
                case DT_DIR:
                    if depth < maxDepth { walk(path, depth: depth + 1) }
                case DT_REG:
                    guard name.hasSuffix(suffix) else { continue }
                    var st = stat()
                    guard lstat(path, &st) == 0 else { continue }
                    let modified = Date(timeIntervalSince1970: Double(st.st_mtimespec.tv_sec) + Double(st.st_mtimespec.tv_nsec) / 1e9)
                    if let since = modifiedSince, modified < since { continue }
                    found.append(FoundFile(path: path, size: UInt64(max(0, st.st_size)), modified: modified, inode: UInt64(st.st_ino)))
                default:
                    continue
                }
            }
        }
        walk(root, depth: 0)
        return found.sorted { $0.path < $1.path }
    }

    /// Calls `line` for each complete line added to `file` since the last call that contains
    /// `needle` (a cheap byte search before any JSON is parsed). Returns true when the file
    /// was read from the start, so the caller must drop what it kept from earlier reads.
    mutating func readNewLines(_ file: FoundFile, containing needle: [UInt8],
                               chunkSize: Int = 1 << 20, line: (Data) -> Void) -> Bool {
        var state = states[file.path] ?? State(inode: file.inode, offset: 0)
        var restarted = states[file.path] == nil
        if state.inode != file.inode || file.size < state.offset {
            state = State(inode: file.inode, offset: 0)
            restarted = true
        }
        defer { states[file.path] = state }
        guard file.size > state.offset else { return restarted }
        // Plain pread into one reused buffer: Foundation's file reads hand back autoreleased
        // chunks, which an async caller would keep alive until the whole file was read.
        let fd = open(file.path, O_RDONLY | O_CLOEXEC)
        guard fd >= 0 else { return restarted }
        defer { close(fd) }

        var buffer = [UInt8](repeating: 0, count: chunkSize)
        var filled = 0                       // bytes of a partial line carried at the front of `buffer`
        var consumed = state.offset          // file offset of buffer[0]
        let end = file.size
        while consumed + UInt64(filled) < end {
            if filled == buffer.count { buffer.append(contentsOf: repeatElement(0, count: buffer.count)) }  // a line longer than the buffer
            let want = min(buffer.count - filled, Int(end - consumed - UInt64(filled)))
            let got = buffer.withUnsafeMutableBytes { raw in
                pread(fd, raw.baseAddress! + filled, want, off_t(consumed + UInt64(filled)))
            }
            guard got > 0 else { break }
            filled += got
            var lineStart = 0
            buffer.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
                guard let base = raw.baseAddress else { return }
                var cursor = 0
                while cursor < filled {
                    guard let hit = memchr(base + cursor, 0x0A, filled - cursor) else { break }
                    let lineEnd = base.distance(to: UnsafeRawPointer(hit))
                    let length = lineEnd - cursor
                    if length > 0, needle.isEmpty || needle.withUnsafeBytes({ n in
                        memmem(base + cursor, length, n.baseAddress, n.count) != nil
                    }) {
                        line(Data(bytes: base + cursor, count: length))
                    }
                    cursor = lineEnd + 1
                }
                lineStart = cursor
            }
            if lineStart > 0 {
                // Move the partial line to the front.
                let rest = filled - lineStart
                if rest > 0 {
                    buffer.withUnsafeMutableBytes { raw in
                        guard let base = raw.baseAddress else { return }
                        memmove(base, base + lineStart, rest)
                    }
                }
                consumed += UInt64(lineStart)
                filled = rest
            }
        }
        state.offset = consumed
        return restarted
    }

    /// Forgets files that are no longer listed.
    mutating func retain(only paths: Set<String>) {
        states = states.filter { paths.contains($0.key) }
    }
}

/// Remembers a folder tree so a steady poll does not list every folder again.
///
/// A folder's modification time changes when an entry is added, removed or renamed, never
/// when a file inside grows. So each poll stats every folder (about 1.5 µs each) and lists
/// only those that changed; it stats the files that were recent last time and the files in
/// changed folders. A file that was old and then grew without its folder changing (a resumed
/// session appending to an old transcript) is seen at the next full pass, every `fullEvery`.
struct TreeIndex: Sendable {
    private struct Folder: Sendable {
        var modified: timespec
        var folders: [String]
        var files: [String]
    }

    private var folders: [String: Folder] = [:]
    /// Files found recent last time, with what `lstat` said.
    private var recent: [String: FoundFile] = [:]
    private var lastFull: Date?

    /// Like `LineFiles.find`, but reusing the previous listing where folders did not change.
    mutating func find(under root: String, suffix: String = ".jsonl", maxDepth: Int, modifiedSince: Date, now: Date,
                       fullEvery: TimeInterval = 600) -> [FoundFile] {
        let full = lastFull.map { now.timeIntervalSince($0) >= fullEvery || now < $0 } ?? true
        if full { lastFull = now }
        var found: [FoundFile] = []
        var seenFolders = Set<String>()

        func walk(_ dir: String, depth: Int) {
            var st = stat()
            guard lstat(dir, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR else { return }
            seenFolders.insert(dir)
            let changed: Bool
            let folder: Folder
            if let cached = folders[dir], cached.modified.tv_sec == st.st_mtimespec.tv_sec,
               cached.modified.tv_nsec == st.st_mtimespec.tv_nsec {
                folder = cached
                changed = false
            } else {
                folder = Self.list(dir, suffix: suffix, modified: st.st_mtimespec)
                folders[dir] = folder
                changed = true
            }
            for name in folder.files {
                let path = dir + "/" + name
                guard full || changed || recent[path] != nil else { continue }
                var fst = stat()
                guard lstat(path, &fst) == 0 else { recent[path] = nil; continue }
                let modified = Date(timeIntervalSince1970: Double(fst.st_mtimespec.tv_sec) + Double(fst.st_mtimespec.tv_nsec) / 1e9)
                let file = FoundFile(path: path, size: UInt64(max(0, fst.st_size)), modified: modified, inode: UInt64(fst.st_ino))
                if modified >= modifiedSince {
                    recent[path] = file
                    found.append(file)
                } else {
                    recent[path] = nil
                }
            }
            if depth < maxDepth { for name in folder.folders { walk(dir + "/" + name, depth: depth + 1) } }
        }
        walk(root, depth: 0)
        let prefix = root + "/"
        folders = folders.filter { !($0.key == root || $0.key.hasPrefix(prefix)) || seenFolders.contains($0.key) }
        recent = recent.filter { !$0.key.hasPrefix(prefix) || seenFolders.contains(($0.key as NSString).deletingLastPathComponent) }
        return found.sorted { $0.path < $1.path }
    }

    private static func list(_ dir: String, suffix: String, modified: timespec) -> Folder {
        var folder = Folder(modified: modified, folders: [], files: [])
        guard let handle = opendir(dir) else { return folder }
        defer { closedir(handle) }
        while let entry = readdir(handle) {
            let name = withUnsafeBytes(of: entry.pointee.d_name) { raw in
                String(decoding: raw.prefix(Int(entry.pointee.d_namlen)), as: UTF8.self)
            }
            if name == "." || name == ".." { continue }
            switch Int32(entry.pointee.d_type) {
            case DT_DIR: folder.folders.append(name)
            case DT_REG where name.hasSuffix(suffix): folder.files.append(name)
            default: continue
            }
        }
        return folder
    }

    /// Folders remembered, for the bounded-memory check.
    var folderCount: Int { folders.count }
}

/// Cuts one JSON object out of a larger document without parsing the rest.
enum JSONSlice {
    /// The object that follows the first occurrence of `key` and a colon, braces balanced and
    /// strings skipped. Nil when the key is absent or not followed by an object (the caller
    /// then decodes the whole document, so a false match costs only time).
    static func object(after key: String, in data: Data) -> Data? {
        let needle = Array(key.utf8)
        return data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Data? in
            guard let base = raw.baseAddress, let hit = memmem(base, raw.count, needle, needle.count) else { return nil }
            var i = base.distance(to: UnsafeRawPointer(hit)) + needle.count
            let bytes = raw.bindMemory(to: UInt8.self)
            while i < bytes.count, [0x20, 0x09, 0x0A, 0x0D].contains(bytes[i]) { i += 1 }
            guard i < bytes.count, bytes[i] == 0x3A else { return nil }                  // :
            i += 1
            while i < bytes.count, [0x20, 0x09, 0x0A, 0x0D].contains(bytes[i]) { i += 1 }
            guard i < bytes.count, bytes[i] == 0x7B else { return nil }                  // {
            let start = i
            var depth = 0
            var inString = false
            while i < bytes.count {
                let b = bytes[i]
                if inString {
                    if b == 0x5C { i += 2; continue }                                   // backslash escape
                    if b == 0x22 { inString = false }
                } else if b == 0x22 {
                    inString = true
                } else if b == 0x7B {
                    depth += 1
                } else if b == 0x7D {
                    depth -= 1
                    if depth == 0 { return Data(bytes: base + start, count: i - start + 1) }
                }
                i += 1
            }
            return nil
        }
    }
}
