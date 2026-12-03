import Foundation
import SightglassEngine

/// Whole-machine power for the speed test. A protocol so tests need no SMC.
public protocol SystemPowerReading: Sendable {
    /// Watts the whole Mac draws now.
    func systemWatts() -> Reading<Double>
}

/// The SMC's system power (key PSTR), through the engine's battery source.
public struct EngineSystemPower: SystemPowerReading {
    private let source: any BatterySource
    /// Reads this Mac.
    public init(source: any BatterySource = SystemBatterySource()) { self.source = source }
    /// `BatteryVitals.systemPowerWatts`.
    public func systemWatts() -> Reading<Double> { source.readBattery().systemPowerWatts }
}

/// The result of one on-demand speed test.
public struct SpeedTestResult: Sendable, Codable, Equatable {
    /// The server asked.
    public var endpoint: ModelServerEndpoint
    /// The model asked.
    public var model: String
    /// Tokens generated.
    public var generatedTokens: Reading<Int>
    /// Generation speed. Measured when the server times generation itself (Ollama `eval_duration`,
    /// LM Studio `stats`, llama.cpp `timings`); otherwise tokens over wall time, an estimate that
    /// includes reading the prompt.
    public var tokensPerSecond: Reading<Double>
    /// Seconds to the first token, where the server reports it.
    public var timeToFirstTokenSeconds: Reading<Double>
    /// Wall time of the request.
    public var wallSeconds: Double
    /// Mean whole-machine power during the test (SMC).
    public var meanSystemWatts: Reading<Double>
    /// Mean whole-machine power in the second before the test.
    public var idleSystemWatts: Reading<Double>
    /// Tokens per watt-hour of whole-machine energy during the test. An estimate: it includes
    /// everything else the Mac did meanwhile.
    public var tokensPerWattHour: Reading<Double>
    /// Tokens per watt-hour of energy above the idle draw measured just before. An estimate.
    public var tokensPerWattHourAboveIdle: Reading<Double>
    /// When the test ran.
    public var ranAt: Date
}

/// Measures tokens per second and per watt-hour. Runs only when the user asks; nothing calls it on a timer.
public struct SpeedTest: Sendable {
    private let http: any HTTPClient
    private let power: any SystemPowerReading
    /// The prompt sent.
    public var prompt = "Write a short paragraph about the sea."
    /// Tokens asked for.
    public var maxTokens = 128
    /// Seconds before the request is abandoned (loading a model can take a while).
    public var timeout: Double = 120
    /// Seconds of power sampling before the request, for the idle draw.
    public var idleSampleSeconds: Double = 1
    /// Seconds between power samples.
    public var powerInterval: Double = 0.25

    /// A test over a loopback-only `http`.
    public init(http: any HTTPClient = RestrictedHTTPClient(allowedHosts: RestrictedHTTPClient.loopbackHosts),
                power: any SystemPowerReading = EngineSystemPower()) {
        self.http = http; self.power = power
    }

    /// The request body for `endpoint`.
    func requestBody(_ kind: ModelServerKind, model: String) -> (path: String, body: Data) {
        let body: [String: Any]
        switch kind {
        case .ollama:
            body = ["model": model, "prompt": prompt, "stream": false, "options": ["num_predict": maxTokens, "temperature": 0]]
            return ("/api/generate", (try? JSONSerialization.data(withJSONObject: body)) ?? Data())
        case .lmStudio:
            body = ["model": model, "messages": [["role": "user", "content": prompt]], "max_tokens": maxTokens, "temperature": 0, "stream": false]
            return ("/api/v0/chat/completions", (try? JSONSerialization.data(withJSONObject: body)) ?? Data())
        case .openAICompatible:
            body = ["model": model, "messages": [["role": "user", "content": prompt]], "max_tokens": maxTokens, "temperature": 0, "stream": false]
            return ("/v1/chat/completions", (try? JSONSerialization.data(withJSONObject: body)) ?? Data())
        }
    }

    /// Runs one test against `model` on `endpoint`.
    public func run(_ endpoint: ModelServerEndpoint, model: String, now: @Sendable () -> Date = { Date() }) async throws -> SpeedTestResult {
        let (path, body) = requestBody(endpoint.kind, model: model)
        guard let url = endpoint.url(path) else { throw SourceError("Bad address for \(endpoint.id)") }

        let idle = await sampleMean(for: idleSampleSeconds)
        let sampler = PowerTrace(power: power, interval: powerInterval)
        let trace = Task { await sampler.run() }
        let clock = ContinuousClock()
        let start = clock.now
        let response: HTTPResponse
        do {
            response = try await http.send(HTTPRequest(url: url, method: "POST", body: body, timeout: timeout))
        } catch {
            trace.cancel()
            throw error
        }
        let wall = (clock.now - start) / .seconds(1)
        trace.cancel()
        let samples = await trace.value
        guard response.status == 200 else { throw SourceError("\(path) answered HTTP \(response.status)") }

        let timing = try Self.parseTiming(endpoint.kind, response.body, wallSeconds: wall)
        let mean: Reading<Double> = samples.isEmpty ? .unavailable(String(localized: "No power reading during the test", bundle: .sightglass)) : .measured(samples.reduce(0, +) / Double(samples.count))
        let energyWh = mean.map { $0 * wall / 3600 }
        let perWh: Reading<Double> = timing.tokens.combined(with: energyWh) { t, wh in wh > 0 ? Double(t) / wh : 0 }
        // A mean of 0 W is no power reading: tokens for no energy is not a figure, and not 0.
        var perWhReading: Reading<Double> = perWh
        if let v = perWh.value { perWhReading = (energyWh.value ?? 0) > 0 ? .estimated(v) : .unavailable(String(localized: "No power reading during the test", bundle: .sightglass)) }
        let aboveIdle: Reading<Double> = mean.combined(with: idle) { m, i in max(0, m - i) * wall / 3600 }
        var perAbove: Reading<Double> = timing.tokens.combined(with: aboveIdle) { t, wh in wh > 0 ? Double(t) / wh : 0 }
        if let v = perAbove.value { perAbove = (aboveIdle.value ?? 0) > 0 ? .estimated(v) : .unavailable(String(localized: "Power did not rise above idle", bundle: .sightglass)) }
        return SpeedTestResult(endpoint: endpoint, model: model, generatedTokens: timing.tokens, tokensPerSecond: timing.tokensPerSecond,
                               timeToFirstTokenSeconds: timing.firstToken, wallSeconds: wall, meanSystemWatts: mean,
                               idleSystemWatts: idle, tokensPerWattHour: perWhReading, tokensPerWattHourAboveIdle: perAbove,
                               ranAt: now())
    }

    private func sampleMean(for seconds: Double) async -> Reading<Double> {
        guard seconds > 0 else { return .unavailable(String(localized: "Idle draw was not sampled", bundle: .sightglass)) }
        var values: [Double] = []
        let clock = ContinuousClock()
        let end = clock.now + .seconds(seconds)
        while clock.now < end {
            if let w = power.systemWatts().value { values.append(w) }
            try? await Task.sleep(for: .seconds(powerInterval))
        }
        return values.isEmpty ? .unavailable(String(localized: "No power reading before the test", bundle: .sightglass)) : .measured(values.reduce(0, +) / Double(values.count))
    }

    /// Token count and speed from a server's answer.
    static func parseTiming(_ kind: ModelServerKind, _ data: Data, wallSeconds: Double)
        throws -> (tokens: Reading<Int>, tokensPerSecond: Reading<Double>, firstToken: Reading<Double>) {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw SourceError("The answer is not JSON")
        }
        func number(_ any: Any?) -> Double? { (any as? NSNumber)?.doubleValue }
        switch kind {
        case .ollama:
            guard let count = number(object["eval_count"]).map({ Int($0) }) else { throw SourceError("Ollama's answer has no eval_count") }
            let speed: Reading<Double> = number(object["eval_duration"]).flatMap { ns in ns > 0 ? .measured(Double(count) / (ns / 1e9)) : nil }
                ?? .unavailable(String(localized: "Ollama did not report eval_duration", bundle: .sightglass))
            let first: Reading<Double> = {
                guard let load = number(object["load_duration"]), let prompt = number(object["prompt_eval_duration"]) else {
                    return .unavailable(String(localized: "Ollama did not report prompt timing", bundle: .sightglass))
                }
                return .measured((load + prompt) / 1e9)
            }()
            return (.measured(count), speed, first)
        case .lmStudio, .openAICompatible:
            let usage = object["usage"] as? [String: Any]
            let completion = number(usage?["completion_tokens"]).map { Int($0) }
            if let stats = object["stats"] as? [String: Any], let tps = number(stats["tokens_per_second"]) {
                let first: Reading<Double> = number(stats["time_to_first_token"]).map { .measured($0) } ?? .unavailable(String(localized: "Not reported", bundle: .sightglass))
                return (completion.map { .measured($0) } ?? .unavailable(String(localized: "No usage in the answer", bundle: .sightglass)), .measured(tps), first)
            }
            if let timings = object["timings"] as? [String: Any], let n = number(timings["predicted_n"]),
               let ms = number(timings["predicted_ms"]), ms > 0 {
                let first: Reading<Double> = number(timings["prompt_ms"]).map { .measured($0 / 1000) } ?? .unavailable(String(localized: "Not reported", bundle: .sightglass))
                return (.measured(Int(n)), .measured(n / (ms / 1000)), first)
            }
            guard let completion else { throw SourceError("The answer has no usage.completion_tokens") }
            let speed: Reading<Double> = wallSeconds > 0 ? .estimated(Double(completion) / wallSeconds) : .unavailable(String(localized: "No elapsed time", bundle: .sightglass))
            return (.measured(completion), speed, .unavailable(String(localized: "This server does not report it", bundle: .sightglass)))
        }
    }
}

/// Samples system power until cancelled.
struct PowerTrace: Sendable {
    let power: any SystemPowerReading
    let interval: Double

    func run() async -> [Double] {
        var values: [Double] = []
        while !Task.isCancelled {
            if let w = power.systemWatts().value { values.append(w) }
            do { try await Task.sleep(for: .seconds(interval)) } catch { break }
        }
        return values
    }
}
