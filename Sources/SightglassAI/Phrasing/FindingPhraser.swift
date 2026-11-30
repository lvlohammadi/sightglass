import Foundation

/// The rule-based sentence reworded by a model server on this Mac, or the reason it was not.
///
/// The rule-based sentence stays the record: a generated one is shown in its place only when it
/// carries every number and name of the original and adds none (`PhrasingCheck`). Generated
/// sentences are for reading in the window; alerts and notifications always use the rule-based one.
public enum PhrasedSentence: Sendable, Equatable {
    /// Reworded and checked.
    case generated(String, model: String)
    /// The rule-based sentence stands; why the model's was not used.
    case ruleBased(reason: String)

    /// The generated text, if there is one.
    public var generatedText: String? { if case .generated(let text, _) = self { text } else { nil } }
}

/// What a generated sentence must keep: the exact numbers (with their decimals and times) and
/// the names of the rule-based sentence, nothing more and nothing less.
public enum PhrasingCheck {
    /// Why a generated sentence was refused, or nil when it passes.
    public static func problem(original: String, generated: String, names: [String] = []) -> String? {
        let text = generated.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "The model answered nothing" }
        guard !text.contains("\n") else { return "The model answered more than one sentence" }
        guard text.count <= max(240, original.count * 2) else { return "The model's sentence was too long" }
        let want = numbers(in: original), got = numbers(in: text)
        if let missing = want.subtracting(got).sorted().first { return "The model dropped \(missing)" }
        if let added = got.subtracting(want).sorted().first { return "The model added \(added)" }
        for name in names where original.contains(name) && !text.contains(name) { return "The model dropped \(name)" }
        if let added = addedNames(original: original, generated: text) { return "The model added \(added)" }
        let originalWords = Set(words(original).map { $0.lowercased() }), generatedWords = Set(words(text).map { $0.lowercased() })
        if let lost = meaningWords.sorted().first(where: { originalWords.contains($0) && !generatedWords.contains($0) }) {
            return "The model dropped “\(lost)”"
        }
        if squeezed(text) == squeezed(original) { return "The model kept the sentence as it was" }
        return nil
    }

    /// Words that carry the finding's meaning and must survive a rewording: negations, levels and bounds.
    static let meaningWords: Set<String> = ["no", "not", "never", "without", "none", "warning", "critical", "serious",
                                            "least", "most", "more", "less", "above", "below", "steadily", "suggests"]

    /// Lowercased with runs of white space made one space, for comparing two sentences.
    static func squeezed(_ s: String) -> String {
        s.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Every number as written: digits with their decimal point, thousands separators and
    /// time colons ("110", "1.5", "07:16", "1,024"), so "1.5 GB" and "15 GB" never match.
    public static func numbers(in text: String) -> Set<String> {
        var out = Set<String>()
        var current = ""
        let chars = Array(text)
        for (i, c) in chars.enumerated() {
            if c.isASCII && c.isNumber {
                current.append(c)
            } else if (c == "." || c == "," || c == ":"), !current.isEmpty, i + 1 < chars.count, chars[i + 1].isASCII && chars[i + 1].isNumber {
                current.append(c)
            } else if !current.isEmpty {
                out.insert(current); current = ""
            }
        }
        if !current.isEmpty { out.insert(current) }
        return out
    }

    /// A capitalised word in the generated sentence, not its first word, that the original does
    /// not contain: a name the model made up.
    public static func addedNames(original: String, generated: String) -> String? {
        let known = Set(words(original).map { $0.lowercased() })
        for (i, word) in words(generated).enumerated() where i > 0 {
            guard let first = word.first, first.isUppercase, !known.contains(word.lowercased()) else { continue }
            if allowedCapitals.contains(word) { continue }
            return word
        }
        return nil
    }

    /// Capitalised words a rewording may use freely.
    static let allowedCapitals: Set<String> = ["I", "Mac", "macOS", "CPU", "GPU"]

    static func words(_ text: String) -> [String] {
        text.split { !($0.isLetter || $0.isNumber || $0 == "'" || $0 == "-") }.map(String.init)
    }
}

/// Rewords rule-based finding sentences with a model on a model server on this Mac.
///
/// Only loopback addresses are contacted: the endpoint's host is checked here as well as by the
/// endpoint itself (a decoded endpoint skips its initialiser) and by the loopback-only client.
/// One request at a time, with a short timeout; any failure leaves the rule-based sentence.
public actor FindingPhraser {
    /// The server asked.
    public let endpoint: ModelServerEndpoint
    /// The model asked.
    public let model: String
    /// Seconds before a request is abandoned. The first request also loads the model.
    public let timeout: Double
    private let http: any HTTPClient

    /// The instruction the model gets with each sentence.
    public static let instruction = """
        Rewrite the sentence below in plain, friendly English for someone reading about their Mac. \
        Keep every number, time, unit and name exactly as written. Do not add any number, name or fact. \
        Answer with the rewritten sentence only, on one line.
        """

    /// A phraser for `model` on `endpoint`, over a loopback-only client unless a test gives one.
    public init(endpoint: ModelServerEndpoint, model: String, timeout: Double = 8,
                http: any HTTPClient = RestrictedHTTPClient(allowedHosts: RestrictedHTTPClient.loopbackHosts)) {
        self.endpoint = endpoint; self.model = model; self.timeout = timeout; self.http = http
    }

    /// True when `host` is this Mac.
    public static func isLoopback(_ host: String) -> Bool { RestrictedHTTPClient.loopbackHosts.contains(host.lowercased()) }

    /// The request for `sentence`: path and JSON body, by server kind.
    func request(_ sentence: String) -> (path: String, body: Data) {
        let messages: [[String: String]] = [["role": "system", "content": Self.instruction], ["role": "user", "content": sentence]]
        let body: [String: Any]
        let path: String
        switch endpoint.kind {
        case .ollama:
            path = "/api/chat"
            body = ["model": model, "messages": messages, "stream": false, "think": false, "keep_alive": "5m",
                    "options": ["temperature": 0, "num_predict": 96]]
        case .lmStudio, .openAICompatible:
            path = "/v1/chat/completions"
            body = ["model": model, "messages": messages, "stream": false, "temperature": 0, "max_tokens": 96]
        }
        return (path, (try? JSONSerialization.data(withJSONObject: body)) ?? Data())
    }

    /// The model's sentence from a server answer, with any reasoning block and quotes removed.
    public static func reply(_ kind: ModelServerKind, _ data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let content: String?
        switch kind {
        case .ollama: content = (object["message"] as? [String: Any])?["content"] as? String
        case .lmStudio, .openAICompatible:
            content = ((object["choices"] as? [[String: Any]])?.first?["message"] as? [String: Any])?["content"] as? String
        }
        guard var text = content else { return nil }
        while let open = text.range(of: "<think>"), let close = text.range(of: "</think>", range: open.upperBound..<text.endIndex) {
            text.removeSubrange(open.lowerBound..<close.upperBound)
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.count >= 2, let f = text.first, let l = text.last, "\"“'".contains(f), "\"”'".contains(l) {
            text = String(text.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
        }
        return text
    }

    /// Rewords `sentence`, keeping `names`. Never throws: a failure is a rule-based result with its reason.
    public func phrase(_ sentence: String, names: [String] = []) async -> PhrasedSentence {
        guard Self.isLoopback(endpoint.host) else {
            return .ruleBased(reason: "Only a model server on this Mac is used; \(endpoint.host) is not")
        }
        let (path, body) = request(sentence)
        guard let url = endpoint.url(path), let host = url.host, Self.isLoopback(host) else {
            return .ruleBased(reason: "Bad address for \(endpoint.id)")
        }
        do {
            let response = try await http.send(HTTPRequest(url: url, method: "POST", body: body, timeout: timeout))
            guard response.status == 200 else { return .ruleBased(reason: "The model server answered HTTP \(response.status)") }
            guard let text = Self.reply(endpoint.kind, response.body) else { return .ruleBased(reason: "The model server's answer was not readable") }
            if let problem = PhrasingCheck.problem(original: sentence, generated: text, names: names) { return .ruleBased(reason: problem) }
            return .generated(text, model: model)
        } catch {
            return .ruleBased(reason: String(describing: error))
        }
    }
}

/// Finds a model to word findings with: the first model server on this Mac's default ports that
/// answers, and on it the model asked for, or else its smallest model that is not for embeddings.
public enum PhrasingModelFinder {
    /// The server and model, or nil when no server on this Mac lists a usable model.
    public static func find(preferred: String?, endpoints: [ModelServerEndpoint] = ModelServerEndpoint.defaults,
                            http: any HTTPClient = RestrictedHTTPClient(allowedHosts: RestrictedHTTPClient.loopbackHosts))
        async -> (endpoint: ModelServerEndpoint, model: String)? {
        for endpoint in endpoints where FindingPhraser.isLoopback(endpoint.host) {
            let path = endpoint.kind == .ollama ? "/api/tags" : "/v1/models"
            guard let url = endpoint.url(path),
                  let response = try? await http.send(HTTPRequest(url: url, timeout: 1)), response.status == 200 else { continue }
            if let model = choose(models(endpoint.kind, response.body), preferred: preferred) { return (endpoint, model) }
        }
        return nil
    }

    /// Model names with their sizes (nil when the server gives none).
    public static func models(_ kind: ModelServerKind, _ data: Data) -> [(name: String, size: Double?)] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        if kind == .ollama {
            return (object["models"] as? [[String: Any]] ?? []).compactMap { m in
                (m["name"] as? String).map { ($0, (m["size"] as? NSNumber)?.doubleValue) }
            }
        }
        return (object["data"] as? [[String: Any]] ?? []).compactMap { m in (m["id"] as? String).map { ($0, nil) } }
    }

    /// The preferred model when listed; otherwise the smallest that is not an embedding model.
    public static func choose(_ models: [(name: String, size: Double?)], preferred: String?) -> String? {
        if let preferred, models.contains(where: { $0.name == preferred }) { return preferred }
        let usable = models.filter { !$0.name.lowercased().contains("embed") }
        return usable.min { ($0.size ?? .infinity, $0.name) < ($1.size ?? .infinity, $1.name) }?.name
    }
}
