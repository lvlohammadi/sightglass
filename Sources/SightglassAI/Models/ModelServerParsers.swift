import Foundation
import SightglassEngine

/// Parsers for the model servers' listings. Pure functions over the response body.
public enum ModelServerParsers {
    /// More than a century away: Ollama writes such a time for a model kept loaded (`keep_alive: -1`).
    static let foreverSeconds: Double = 100 * 365 * 86_400

    /// Ollama `GET /api/ps`: loaded models. `size` is the memory the loaded model takes
    /// (what `ollama ps` prints as SIZE), `size_vram` the part of it on the GPU.
    /// `onDisk` comes from `/api/tags`, by model name.
    public static func ollamaRunning(_ data: Data, onDisk: [String: UInt64] = [:], now: Date) throws -> [LocalModel] {
        struct Response: Decodable { var models: [Model]? }
        struct Model: Decodable {
            var name: String?
            var model: String?
            var size: Int64?
            var size_vram: Int64?
            var expires_at: String?
            var context_length: Int?
            var details: Details?
        }
        struct Details: Decodable { var parameter_size: String?; var quantization_level: String? }
        let response: Response
        do { response = try JSONDecoder().decode(Response.self, from: data) } catch {
            throw SourceError("Ollama's /api/ps answer is not the expected JSON")
        }
        guard let models = response.models else { throw SourceError("Ollama's /api/ps answer has no models list") }
        return models.compactMap { m in
            guard let name = m.name ?? m.model else { return nil }
            let held: Reading<UInt64> = m.size.flatMap { $0 >= 0 ? .measured(UInt64($0)) : nil }
                ?? .unavailable(String(localized: "Ollama did not report the model's size in memory", bundle: .sightglass))
            let expires = m.expires_at.flatMap(AITime.parseISO8601)
            let (until, kept) = untilUnload(expires, now: now, server: "Ollama")
            let disk: Reading<UInt64> = onDisk[name].map { .measured($0) } ?? .unavailable(String(localized: "Not in Ollama's /api/tags listing", bundle: .sightglass))
            return LocalModel(name: name, loaded: .measured(true), sizeBytes: disk, memoryHeldBytes: held,
                              unloadsAt: kept ? nil : expires, untilUnloadSeconds: until, keptLoaded: kept,
                              contextLength: m.context_length, quantization: m.details?.quantization_level,
                              parameterSize: m.details?.parameter_size, type: nil,
                              gpuBytes: m.size_vram.flatMap { $0 >= 0 ? .measured(UInt64($0)) : nil }
                                ?? .unavailable(String(localized: "Ollama did not report the GPU share", bundle: .sightglass)))
        }
    }

    /// Ollama `GET /api/tags`: model name → size on disk.
    public static func ollamaTags(_ data: Data) -> [String: UInt64] {
        struct Response: Decodable { var models: [Model]? }
        struct Model: Decodable { var name: String?; var model: String?; var size: Int64? }
        guard let r = try? JSONDecoder().decode(Response.self, from: data) else { return [:] }
        var out: [String: UInt64] = [:]
        for m in r.models ?? [] {
            guard let size = m.size, size >= 0 else { continue }
            if let n = m.name { out[n] = UInt64(size) }
            if let n = m.model { out[n] = UInt64(size) }
        }
        return out
    }

    /// Ollama `GET /api/version`.
    public static func ollamaVersion(_ data: Data) -> String? {
        struct Response: Decodable { var version: String? }
        return (try? JSONDecoder().decode(Response.self, from: data))?.version
    }

    /// LM Studio `GET /api/v0/models`: every downloaded model with `state` "loaded" or "not-loaded".
    /// LM Studio does not report sizes or memory here; the server process's footprint is the measured figure.
    public static func lmStudioModels(_ data: Data) throws -> [LocalModel] {
        struct Response: Decodable { var data: [Model]? }
        struct Model: Decodable {
            var id: String?
            var type: String?
            var quantization: String?
            var state: String?
            var max_context_length: Int?
            var loaded_context_length: Int?
            var size_bytes: Int64?
        }
        let response: Response
        do { response = try JSONDecoder().decode(Response.self, from: data) } catch {
            throw SourceError("LM Studio's /api/v0/models answer is not the expected JSON")
        }
        guard let list = response.data else { throw SourceError("LM Studio's answer has no data list") }
        return list.compactMap { m in
            guard let id = m.id else { return nil }
            let loaded: Reading<Bool> = switch m.state {
            case "loaded": .measured(true)
            case "not-loaded": .measured(false)
            default: .unavailable(String(localized: "LM Studio did not say whether it is loaded", bundle: .sightglass))
            }
            let size: Reading<UInt64> = m.size_bytes.flatMap { $0 >= 0 ? .measured(UInt64($0)) : nil }
                ?? .unavailable(String(localized: "LM Studio does not report model sizes", bundle: .sightglass))
            return LocalModel(name: id, loaded: loaded, sizeBytes: size,
                              memoryHeldBytes: .unavailable(String(localized: "LM Studio does not report memory per model; see the server's footprint", bundle: .sightglass)),
                              unloadsAt: nil, untilUnloadSeconds: .unavailable(String(localized: "LM Studio does not report its unload timer", bundle: .sightglass)),
                              keptLoaded: false, contextLength: m.loaded_context_length ?? m.max_context_length,
                              quantization: m.quantization, parameterSize: nil, type: m.type,
                              gpuBytes: .unavailable(String(localized: "LM Studio does not report the GPU share", bundle: .sightglass)))
        }
    }

    /// What an OpenAI-compatible `/v1/models` says, and which server it seems to be.
    public struct OpenAIListing: Sendable, Equatable {
        /// Models listed.
        public var models: [LocalModel]
        /// "llama.cpp" when `owned_by` says so; nil otherwise.
        public var serverName: String?
    }

    /// OpenAI-compatible `GET /v1/models`. Requires `{"data": [...]}`, so an unrelated web server
    /// on the same port is not mistaken for a model server. Most such servers list what they can
    /// serve, not what is loaded; llama.cpp lists the one model it has loaded, with its size.
    public static func openAIModels(_ data: Data) throws -> OpenAIListing {
        struct Response: Decodable { var object: String?; var data: [Model]? }
        struct Model: Decodable { var id: String?; var owned_by: String?; var meta: Meta? }
        struct Meta: Decodable { var size: Int64?; var n_params: Int64?; var n_ctx_train: Int? }
        let response: Response
        do { response = try JSONDecoder().decode(Response.self, from: data) } catch {
            throw SourceError("The answer to /v1/models is not a model listing")
        }
        guard let list = response.data else { throw SourceError("The answer to /v1/models has no data list") }
        let isLlamaCpp = list.contains { $0.owned_by == "llamacpp" }
        let models = list.compactMap { m -> LocalModel? in
            guard let id = m.id else { return nil }
            let size: Reading<UInt64> = m.meta?.size.flatMap { $0 >= 0 ? .measured(UInt64($0)) : nil }
                ?? .unavailable(String(localized: "This server does not report model sizes", bundle: .sightglass))
            let params = m.meta?.n_params.map { String(format: "%.1fB", Double($0) / 1e9) }
            return LocalModel(name: id,
                              loaded: isLlamaCpp ? .measured(true) : .unavailable(String(localized: "This server lists models it can serve, not which are in memory", bundle: .sightglass)),
                              sizeBytes: size,
                              memoryHeldBytes: .unavailable(String(localized: "This server does not report memory per model; see the server's footprint", bundle: .sightglass)),
                              unloadsAt: nil, untilUnloadSeconds: .unavailable(String(localized: "This server does not report an unload timer", bundle: .sightglass)),
                              keptLoaded: false, contextLength: m.meta?.n_ctx_train, quantization: nil, parameterSize: params,
                              type: nil, gpuBytes: .unavailable(String(localized: "This server does not report the GPU share", bundle: .sightglass)))
        }
        return OpenAIListing(models: models, serverName: isLlamaCpp ? "llama.cpp" : nil)
    }

    /// Seconds until `expires` and whether the model is kept loaded indefinitely.
    static func untilUnload(_ expires: Date?, now: Date, server: String) -> (Reading<Double>, Bool) {
        guard let expires else { return (.unavailable(String(localized: "\(server) did not report when it unloads", bundle: .sightglass)), false) }
        let remaining = expires.timeIntervalSince(now)
        if remaining > foreverSeconds { return (.unavailable(String(localized: "Kept loaded until \(server) stops", bundle: .sightglass)), true) }
        if remaining <= 0 { return (.unavailable(String(localized: "Unloading now", bundle: .sightglass)), false) }
        return (.measured(remaining), false)
    }
}
