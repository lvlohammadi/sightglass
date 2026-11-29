import Darwin
import Foundation

/// A process that uses a folder.
public struct FolderUse: Sendable, Codable, Equatable {
    /// Process id.
    public var pid: Int32
    /// Process name.
    public var name: String
    /// How it uses the folder: "working directory", "executable", "open file".
    public var how: String
    /// The path involved.
    public var path: String

    /// Creates a record.
    public init(pid: Int32, name: String, how: String, path: String) {
        self.pid = pid
        self.name = name
        self.how = how
        self.path = path
    }
}

/// Tells which processes use a folder.
public protocol FolderUseProbing: Sendable {
    /// Processes whose working directory is inside `project`, whose executable is inside `folder`,
    /// or that hold a file open inside `folder`.
    func uses(folder: String, project: String) -> [FolderUse]
}

/// Reads the process table and each readable process's open files through libproc.
/// Processes of other users cannot be read without elevated access and are not seen.
public struct SystemFolderUseProbe: FolderUseProbing {
    private let listing: any ProcessListing

    /// Creates a probe over a process listing.
    public init(listing: any ProcessListing = SystemProcessListing()) {
        self.listing = listing
    }

    public func uses(folder: String, project: String) -> [FolderUse] {
        var found: [FolderUse] = []
        for p in listing.processes() {
            if let cwd = p.workingDirectory, ScanRoots.isInside(cwd, project) {
                found.append(FolderUse(pid: p.pid, name: p.name, how: "working directory", path: cwd))
            } else if let exe = p.executablePath, ScanRoots.isInside(exe, folder) {
                found.append(FolderUse(pid: p.pid, name: p.name, how: "executable", path: exe))
            } else if let open = Self.openFile(pid: p.pid, inside: folder) {
                found.append(FolderUse(pid: p.pid, name: p.name, how: "open file", path: open))
            }
        }
        return found
    }

    /// The first open vnode of `pid` inside `folder`, if any.
    static func openFile(pid: Int32, inside folder: String) -> String? {
        let size = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard size > 0 else { return nil }
        let count = Int(size) / MemoryLayout<proc_fdinfo>.stride
        var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: count + 16)
        let filled = fds.withUnsafeMutableBytes { raw in
            proc_pidinfo(pid, PROC_PIDLISTFDS, 0, raw.baseAddress, Int32(raw.count))
        }
        guard filled > 0 else { return nil }
        let n = Int(filled) / MemoryLayout<proc_fdinfo>.stride
        for fd in fds.prefix(n) where fd.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) {
            var info = vnode_fdinfowithpath()
            let got = proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDVNODEPATHINFO, &info, Int32(MemoryLayout<vnode_fdinfowithpath>.size))
            guard got == Int32(MemoryLayout<vnode_fdinfowithpath>.size) else { continue }
            let path = withUnsafeBytes(of: info.pvip.vip_path) { raw in
                String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
            }
            if ScanRoots.isInside(path, folder) { return path }
        }
        return nil
    }
}
