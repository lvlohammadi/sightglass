import Foundation
import SightglassEngine

/// The kind of local model server, which decides how it is asked.
public enum ModelServerKind: String, Sendable, Codable, CaseIterable {
    /// Ollama's own API (`/api/ps`, `/api/version`).
    case ollama
    /// LM Studio's REST API (`/api/v0/models`).
    case lmStudio = "lm-studio"
    /// Any server with OpenAI's `/v1/models`: MLX, llama.cpp, vLLM, LocalAI, Jan …
    case openAICompatible = "openai-compatible"

    /// The name shown when the server does not name itself.
    public var displayName: String {
        switch self {
        case .ollama: "Ollama"
        case .lmStudio: "LM Studio"
        case .openAICompatible: "OpenAI-compatible server"
        }
    }
}

/// Where a model server listens. Only loopback hosts are ever accepted.
public struct ModelServerEndpoint: Sendable, Codable, Hashable, Identifiable {
    /// How to ask it.
    public var kind: ModelServerKind
    /// "127.0.0.1", "localhost" or "::1".
    public var host: String
    /// TCP port.
    public var port: UInt16
    /// Whether the user added it (otherwise a default port or the process list found it).
    public var userAdded: Bool

    /// "kind@host:port".
    public var id: String { "\(kind.rawValue)@\(host):\(port)" }

    /// An endpoint; fails for any host that is not loopback.
    public init(kind: ModelServerKind, host: String = "127.0.0.1", port: UInt16, userAdded: Bool = false) throws {
        let h = host.lowercased()
        guard RestrictedHTTPClient.loopbackHosts.contains(h) else {
            throw SourceError("Only this Mac is contacted: \(host) is not localhost")
        }
        self.kind = kind; self.host = h; self.port = port; self.userAdded = userAdded
    }

    /// A URL on this endpoint.
    public func url(_ path: String) -> URL? {
        let h = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        return URL(string: "http://\(h):\(port)\(path)")
    }

    /// Ports probed when nothing else is known: Ollama 11434, LM Studio 1234, and 8080 (mlx_lm.server
    /// and llama.cpp's default). Port 5000 is left out: macOS's AirPlay Receiver listens there.
    public static let defaults: [ModelServerEndpoint] = [
        (ModelServerKind.ollama, UInt16(11434)), (.lmStudio, 1234), (.openAICompatible, 8080),
    ].compactMap { try? ModelServerEndpoint(kind: $0.0, port: $0.1) }
}

/// A model as the server lists it.
public struct LocalModel: Sendable, Codable, Equatable, Identifiable {
    /// The server's name for it.
    public var name: String
    /// The name.
    public var id: String { name }
    /// Whether it is loaded in memory. Unavailable for servers that list models they have not loaded.
    public var loaded: Reading<Bool>
    /// Size of the weights on disk, as the server reports it.
    public var sizeBytes: Reading<UInt64>
    /// Memory the server says the loaded model takes (Ollama: `size`, the SIZE column of `ollama ps`).
    public var memoryHeldBytes: Reading<UInt64>
    /// When the server will unload it, as reported.
    public var unloadsAt: Date?
    /// Seconds until unload, measured from `unloadsAt`; "never" when kept loaded.
    public var untilUnloadSeconds: Reading<Double>
    /// Whether the server keeps it loaded with no timeout.
    public var keptLoaded: Bool
    /// Context length the model was loaded with, if reported.
    public var contextLength: Int?
    /// "Q4_K_M", "4bit" …
    public var quantization: String?
    /// "8.0B" …
    public var parameterSize: String?
    /// "llm", "embeddings", "vlm" …
    public var type: String?
    /// Part of `memoryHeldBytes` on the GPU, as reported (Ollama: `size_vram`).
    public var gpuBytes: Reading<UInt64>
    /// Generation speed the server reports while serving (llama.cpp `/metrics`; vLLM's token
    /// counter over the last two reads). Unavailable for servers that report none.
    public var tokensPerSecond: Reading<Double> = .unavailable("This server reports no generation speed")
    /// Share of the context (KV cache) in use, 0…1, as the server reports it (llama.cpp, vLLM `/metrics`).
    public var contextInUse: Reading<Double> = .unavailable("This server reports no context use")
}

/// The server's own processes on this Mac, from the engine's process data.
public struct ServerProcessCost: Sendable, Codable, Equatable {
    /// Its processes.
    public var pids: [Int32]
    /// Physical footprint of all of them, as Activity Monitor shows it.
    public var footprintBytes: Reading<UInt64>
    /// Share of one core over the window.
    public var cpu: Reading<Double>
    /// CPU energy over the window, watts (no GPU energy: macOS does not charge it to processes).
    public var energyWatts: Reading<Double>
    /// How the processes were tied to the server.
    public var basis: String
}

/// One local model server.
public struct ModelServer: Sendable, Codable, Equatable, Identifiable {
    /// The endpoint id. Port 0 stands for "no port seen", which two servers of one kind can share,
    /// so the first process id is added there.
    public var id: String {
        if endpoint.port == 0, let pid = process?.pids.first { return "\(endpoint.id)#\(pid)" }
        return endpoint.id
    }
    /// Where it listens.
    public var endpoint: ModelServerEndpoint
    /// "Ollama 0.13.1", "LM Studio", "llama.cpp" …
    public var name: String
    /// Server version, where reported.
    public var version: String?
    /// True when it answered; false when it was found in the process list but did not answer.
    public var reachable: Bool
    /// Why it did not answer.
    public var unreachableReason: String?
    /// Models the server lists.
    public var models: [LocalModel]
    /// The server's own processes.
    public var process: ServerProcessCost?
    /// When it was asked.
    public var checkedAt: Date
}

/// All local model servers at one moment.
public struct ModelServersReport: Sendable, Codable, Equatable {
    /// Servers found.
    public var servers: [ModelServer]
    /// System GPU load beside them. A correlation only: macOS does not say which process uses the GPU.
    public var systemGPU: Reading<Double>
    /// What the GPU figure means.
    public var systemGPUNote: String
    /// Why `servers` is empty, if it is.
    public var noneFoundReason: String?
    /// When this report was made.
    public var takenAt: Date

    /// A report.
    public init(servers: [ModelServer], systemGPU: Reading<Double>, systemGPUNote: String, noneFoundReason: String?, takenAt: Date) {
        self.servers = servers; self.systemGPU = systemGPU; self.systemGPUNote = systemGPUNote
        self.noneFoundReason = noneFoundReason; self.takenAt = takenAt
    }
}

extension LocalModel {
    /// Decodes records written before `tokensPerSecond` and `contextInUse` existed.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        loaded = try c.decode(Reading<Bool>.self, forKey: .loaded)
        sizeBytes = try c.decode(Reading<UInt64>.self, forKey: .sizeBytes)
        memoryHeldBytes = try c.decode(Reading<UInt64>.self, forKey: .memoryHeldBytes)
        unloadsAt = try c.decodeIfPresent(Date.self, forKey: .unloadsAt)
        untilUnloadSeconds = try c.decode(Reading<Double>.self, forKey: .untilUnloadSeconds)
        keptLoaded = try c.decode(Bool.self, forKey: .keptLoaded)
        contextLength = try c.decodeIfPresent(Int.self, forKey: .contextLength)
        quantization = try c.decodeIfPresent(String.self, forKey: .quantization)
        parameterSize = try c.decodeIfPresent(String.self, forKey: .parameterSize)
        type = try c.decodeIfPresent(String.self, forKey: .type)
        gpuBytes = try c.decode(Reading<UInt64>.self, forKey: .gpuBytes)
        tokensPerSecond = try c.decodeIfPresent(Reading<Double>.self, forKey: .tokensPerSecond) ?? tokensPerSecond
        contextInUse = try c.decodeIfPresent(Reading<Double>.self, forKey: .contextInUse) ?? contextInUse
    }
}
