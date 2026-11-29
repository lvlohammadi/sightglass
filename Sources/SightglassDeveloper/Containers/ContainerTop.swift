import Foundation

/// The processes inside a container, as the runtime's `top` lists them.
public struct ContainerProcess: Sendable, Codable, Equatable, Identifiable {
    /// Process id as the runtime's VM sees it (not a pid on this Mac).
    public var pid: String
    /// Parent process id, when the listing has it.
    public var parentPid: String?
    /// The command line.
    public var command: String
    /// CPU time so far, as `ps` prints it, when listed.
    public var time: String?

    /// The pid.
    public var id: String { pid }

    /// A process entry.
    public init(pid: String, parentPid: String? = nil, command: String, time: String? = nil) {
        self.pid = pid; self.parentPid = parentPid; self.command = command; self.time = time
    }

    /// The rows of a `top` answer, matched to their titles (`PID`, `PPID`, `CMD` or `COMMAND`, `TIME`).
    public static func parse(titles: [String], rows: [[String]]) -> [ContainerProcess] {
        func column(_ names: String...) -> Int? { titles.firstIndex { names.contains($0.uppercased()) } }
        guard let pid = column("PID"), let command = column("CMD", "COMMAND", "ARGS") else { return [] }
        let ppid = column("PPID"), time = column("TIME")
        return rows.compactMap { row in
            guard row.indices.contains(pid), row.indices.contains(command) else { return nil }
            return ContainerProcess(pid: row[pid], parentPid: ppid.flatMap { row.indices.contains($0) ? row[$0] : nil },
                                    command: row[command], time: time.flatMap { row.indices.contains($0) ? row[$0] : nil })
        }
    }
}

struct DockerTop: Decodable {
    var Titles: [String]?
    var Processes: [[String]]?
}

extension DockerClient {
    /// `GET /containers/{id}/top`: the processes inside a running container. Reads only.
    public func processes(_ id: String) throws -> [ContainerProcess] {
        let top: DockerTop = try getJSON("/containers/\(Self.escape(id))/top")
        return ContainerProcess.parse(titles: top.Titles ?? [], rows: top.Processes ?? [])
    }

    func getJSON<T: Decodable>(_ path: String) throws -> T {
        let response = try http.request("GET", path)
        guard (200..<300).contains(response.status) else { throw Self.error(response) }
        return try JSONDecoder().decode(T.self, from: response.body)
    }
}
