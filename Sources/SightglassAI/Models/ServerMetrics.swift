import Foundation
import Synchronization

/// Generation speed and context use from a server's Prometheus `/metrics` page, as llama.cpp's
/// server (started with `--metrics`) and vLLM document them. Other servers have no such page.
public struct ServerMetrics: Sendable, Equatable {
    /// Tokens per second, when the page states it directly (llama.cpp).
    public var tokensPerSecond: Double?
    /// Generated tokens so far, a counter (vLLM): a speed needs two reads.
    public var generatedTokens: Double?
    /// Context (KV cache) in use, 0…1.
    public var contextInUse: Double?

    /// The figures in a `/metrics` page; nil when it has none of them.
    public static func parse(_ text: String) -> ServerMetrics? {
        var values: [String: Double] = [:]
        for line in text.split(separator: "\n") where !line.hasPrefix("#") {
            // "name{labels} value [timestamp]": the value is the first field after the name and labels.
            let line = Substring(line)
            let nameEnd = line.firstIndex(where: { $0 == "{" || $0 == " " }) ?? line.endIndex
            let rest = line.lastIndex(of: "}").map { line[line.index(after: $0)...] } ?? line[nameEnd...]
            guard let field = rest.split(separator: " ").first, let value = Double(field), value.isFinite else { continue }
            // Labelled series of one name (vLLM's per-model labels) add up.
            let name = String(line[..<nameEnd])
            values[name, default: 0] += value
        }
        var m = ServerMetrics()
        m.tokensPerSecond = values["llamacpp:predicted_tokens_seconds"]
        m.contextInUse = (values["llamacpp:kv_cache_usage_ratio"] ?? values["vllm:kv_cache_usage_perc"] ?? values["vllm:gpu_cache_usage_perc"])
            .map { min(max($0, 0), 1) }
        m.generatedTokens = values["vllm:generation_tokens_total"]
        return m == ServerMetrics() ? nil : m
    }
}

/// Turns counters into rates across reads, per endpoint.
final class CounterRates: Sendable {
    private let last = Mutex<[String: (value: Double, at: Date)]>([:])

    /// Units per second since the previous read of `key`; nil on the first read or after a reset.
    func rate(_ key: String, value: Double, at now: Date) -> Double? {
        last.withLock { stored in
            defer { stored[key] = (value, now) }
            guard let previous = stored[key], now > previous.at, value >= previous.value else { return nil }
            return (value - previous.value) / now.timeIntervalSince(previous.at)
        }
    }
}
