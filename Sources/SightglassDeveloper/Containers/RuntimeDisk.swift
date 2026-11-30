import Foundation
import SightglassEngine

/// One kind of runtime storage, as `docker system df` reports it.
public struct RuntimeDiskCategory: Sendable, Codable, Equatable {
    /// "Images", "Containers", "Local volumes", "Build cache".
    public var name: String
    public var count: Int
    /// Items in use (images with containers, running containers, referenced volumes, cache in use).
    public var active: Int
    public var size: Reading<UInt64>
    /// What removing unused items would free.
    public var reclaimable: Reading<UInt64>

    /// A category.
    public init(name: String, count: Int, active: Int, size: Reading<UInt64>, reclaimable: Reading<UInt64>) {
        self.name = name; self.count = count; self.active = active; self.size = size; self.reclaimable = reclaimable
    }
}

/// A runtime's disk use from `GET /system/df`. Runtimes on API 1.52 and later send their own
/// totals, which the `docker system df` command prints and which are used as they are. For older
/// runtimes the figures are computed as docker/cli `formatter/disk_usage.go` does:
/// - Images: size is `LayersSize`; reclaimable is that minus `Size − SharedSize` of every image
///   a container uses (images with a size of −1 are skipped).
/// - Containers: size is the sum of `SizeRw`; reclaimable is the sum over containers not running.
/// - Volumes: size is the sum of `UsageData.Size`; reclaimable the sum where `RefCount` is 0.
///   A size of −1 means the runtime did not compute it: the total is then an estimate.
/// - Build cache: size is the sum of `Size` over records not `Shared`; reclaimable is the sum
///   over records neither `Shared` nor `InUse`.
public struct RuntimeDisk: Sendable, Codable, Equatable {
    public var images: RuntimeDiskCategory
    public var containers: RuntimeDiskCategory
    public var volumes: RuntimeDiskCategory
    public var buildCache: RuntimeDiskCategory

    /// The four categories in `docker system df` order.
    public var categories: [RuntimeDiskCategory] { [images, containers, volumes, buildCache] }

    /// Everything reclaimable; an estimate when any part is.
    public var reclaimable: Reading<UInt64> {
        categories.reduce(Reading<UInt64>.measured(0)) { $0.combined(with: $1.reclaimable, +) }
    }

    /// The runtime's own totals (`ImageUsage`, `ContainerUsage`, `VolumeUsage`, `BuildCacheUsage`,
    /// API 1.52 and later) when present, as the `docker` command shows them; otherwise computed.
    init(_ df: DockerSystemDF) {
        self.init(computed: df)
        func apply(_ u: DockerSystemDF.Usage?, to c: inout RuntimeDiskCategory) {
            guard let u else { return }
            if let n = u.totalCount { c.count = n }
            if let a = u.activeCount { c.active = a }
            if let t = u.totalSize, t >= 0 { c.size = .measured(UInt64(t)) }
            if let r = u.reclaimable, r >= 0 { c.reclaimable = .measured(UInt64(r)) }
        }
        apply(df.imageUsage, to: &images)
        apply(df.containerUsage, to: &containers)
        apply(df.volumeUsage, to: &volumes)
        apply(df.buildCacheUsage, to: &buildCache)
    }

    /// Computes the figures from the item lists, for runtimes without the usage totals.
    init(computed df: DockerSystemDF) {
        let imgs = df.images ?? []
        var used: Int64 = 0
        for i in imgs where (i.containers ?? 0) > 0 {
            guard let size = i.size, let shared = i.sharedSize, size >= 0, shared >= 0 else { continue }
            used += size - shared
        }
        let layers = df.layersSize.map { UInt64(max(0, $0)) }
        images = RuntimeDiskCategory(
            name: "Images", count: imgs.count, active: imgs.filter { ($0.containers ?? 0) > 0 }.count,
            size: layers.map { .measured($0) } ?? .unavailable(String(localized: "The runtime did not report its layer size", bundle: .sightglass)),
            reclaimable: layers.map { .measured(UInt64(max(0, Int64($0) - used))) } ?? .unavailable(String(localized: "The runtime did not report its layer size", bundle: .sightglass)))

        let ctrs = df.containers ?? []
        let rw = ctrs.reduce(Int64(0)) { $0 + max(0, $1.sizeRw ?? 0) }
        let idle = ctrs.filter { $0.state != "running" }.reduce(Int64(0)) { $0 + max(0, $1.sizeRw ?? 0) }
        let rwKnown = ctrs.allSatisfy { $0.sizeRw != nil }
        containers = RuntimeDiskCategory(
            name: "Containers", count: ctrs.count, active: ctrs.filter { $0.state == "running" }.count,
            size: rwKnown ? .measured(UInt64(rw)) : .estimated(UInt64(rw)),
            reclaimable: rwKnown ? .measured(UInt64(idle)) : .estimated(UInt64(idle)))

        let vols = df.volumes ?? []
        let known = vols.filter { ($0.usageData?.size ?? -1) >= 0 }
        let vSize = known.reduce(Int64(0)) { $0 + ($1.usageData?.size ?? 0) }
        let vFree = known.filter { $0.usageData?.refCount == 0 }.reduce(Int64(0)) { $0 + ($1.usageData?.size ?? 0) }
        let complete = known.count == vols.count
        volumes = RuntimeDiskCategory(
            name: "Local volumes", count: vols.count, active: vols.filter { ($0.usageData?.refCount ?? 0) > 0 }.count,
            size: vols.isEmpty ? .measured(0) : known.isEmpty ? .unavailable(String(localized: "The runtime did not compute volume sizes", bundle: .sightglass))
                : complete ? .measured(UInt64(vSize)) : .estimated(UInt64(vSize)),
            reclaimable: vols.isEmpty ? .measured(0) : known.isEmpty ? .unavailable(String(localized: "The runtime did not compute volume sizes", bundle: .sightglass))
                : complete ? .measured(UInt64(vFree)) : .estimated(UInt64(vFree)))

        let cache = df.buildCache ?? []
        let own = cache.filter { !($0.shared ?? false) }
        buildCache = RuntimeDiskCategory(
            name: "Build cache", count: cache.count, active: cache.filter { $0.inUse ?? false }.count,
            size: .measured(UInt64(own.reduce(Int64(0)) { $0 + max(0, $1.size ?? 0) })),
            reclaimable: .measured(UInt64(own.filter { !($0.inUse ?? false) }.reduce(Int64(0)) { $0 + max(0, $1.size ?? 0) })))
    }
}

/// The parts of `GET /system/df` the figures need.
struct DockerSystemDF: Decodable {
    init() {}
    struct Image: Decodable {
        var containers: Int?; var size: Int64?; var sharedSize: Int64?
        enum CodingKeys: String, CodingKey { case containers = "Containers", size = "Size", sharedSize = "SharedSize" }
    }
    struct Container: Decodable {
        var state: String?; var sizeRw: Int64?
        enum CodingKeys: String, CodingKey { case state = "State", sizeRw = "SizeRw" }
    }
    struct Volume: Decodable {
        struct Usage: Decodable {
            var size: Int64?; var refCount: Int?
            enum CodingKeys: String, CodingKey { case size = "Size", refCount = "RefCount" }
        }
        var usageData: Usage?
        enum CodingKeys: String, CodingKey { case usageData = "UsageData" }
    }
    struct Cache: Decodable {
        var size: Int64?; var inUse: Bool?; var shared: Bool?
        enum CodingKeys: String, CodingKey { case size = "Size", inUse = "InUse", shared = "Shared" }
    }
    struct Usage: Decodable {
        var activeCount: Int?; var totalCount: Int?; var totalSize: Int64?; var reclaimable: Int64?
        enum CodingKeys: String, CodingKey {
            case activeCount = "ActiveCount", totalCount = "TotalCount", totalSize = "TotalSize", reclaimable = "Reclaimable"
        }
    }
    var imageUsage: Usage?
    var containerUsage: Usage?
    var volumeUsage: Usage?
    var buildCacheUsage: Usage?
    var layersSize: Int64?
    var images: [Image]?
    var containers: [Container]?
    var volumes: [Volume]?
    var buildCache: [Cache]?
    enum CodingKeys: String, CodingKey {
        case layersSize = "LayersSize", images = "Images", containers = "Containers", volumes = "Volumes", buildCache = "BuildCache"
        case imageUsage = "ImageUsage", containerUsage = "ContainerUsage", volumeUsage = "VolumeUsage", buildCacheUsage = "BuildCacheUsage"
    }
}

/// A container's log output, split from the runtime's stream format.
public enum ContainerLogs {
    /// Lines from a `/containers/{id}/logs` body. Without a TTY the runtime frames each chunk
    /// with an 8-byte header (stream, 0, 0, 0, then a big-endian length); with one, the body is
    /// plain text. Lines are cut at `maxLineLength` and only the last `maxLines` are kept.
    public static func lines(from body: Data, maxLines: Int = 200, maxLineLength: Int = 400) -> [String] {
        let bytes = [UInt8](body)
        var text = Data()
        if bytes.count >= 8, [0, 1, 2].contains(bytes[0]), bytes[1] == 0, bytes[2] == 0, bytes[3] == 0 {
            var i = 0
            while i + 8 <= bytes.count {
                let length = Int(bytes[i + 4]) << 24 | Int(bytes[i + 5]) << 16 | Int(bytes[i + 6]) << 8 | Int(bytes[i + 7])
                let start = i + 8, end = min(bytes.count, start + length)
                text.append(contentsOf: bytes[start..<end])
                i = end
            }
        } else {
            text = body
        }
        let all = String(decoding: text, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: false)
        let trimmed = all.last == "" ? all.dropLast() : all[...]
        return trimmed.suffix(maxLines).map { String($0.prefix(maxLineLength)) }
    }
}

extension DockerClient {
    /// `GET /system/df`: images, containers, volumes and build cache with their sizes.
    public func diskUsage() throws -> RuntimeDisk {
        let response = try http.request("GET", "/system/df")
        guard (200..<300).contains(response.status) else { throw Self.error(response) }
        return try Self.decodeDiskUsage(response.body)
    }

    /// Decodes a `/system/df` body, for previews and tests that hold one.
    public static func decodeDiskUsage(_ body: Data) throws -> RuntimeDisk {
        RuntimeDisk(try JSONDecoder().decode(DockerSystemDF.self, from: body))
    }

    /// A disk use with nothing known.
    public static var emptyDisk: RuntimeDisk {
        RuntimeDisk(DockerSystemDF())
    }

    /// The last `tail` lines of a container's output (stdout and stderr), bounded.
    public func logTail(_ id: String, tail: Int = 200) throws -> [String] {
        let response = try http.request("GET", "/containers/\(Self.escape(id))/logs?stdout=1&stderr=1&tail=\(max(1, min(tail, 1000)))")
        guard (200..<300).contains(response.status) else { throw Self.error(response) }
        return ContainerLogs.lines(from: response.body, maxLines: tail)
    }
}
