import Foundation
import SightglassEngine

/// Actions on a local model server, loopback only.
public enum ModelServerActions {
    /// Unloads `model` from Ollama by asking it to keep the model for zero seconds, as Ollama's
    /// documentation describes (`keep_alive: 0`). Returns why it failed, or nil.
    /// Other servers have no documented unload request, so the panel offers none for them.
    public static func unload(_ endpoint: ModelServerEndpoint, model: String, http: any HTTPClient) async -> String? {
        guard endpoint.kind == .ollama, let url = endpoint.url("/api/generate") else { return "This server has no unload request" }
        let body = try? JSONSerialization.data(withJSONObject: ["model": model, "keep_alive": 0])
        do {
            let response = try await http.send(HTTPRequest(url: url, method: "POST", body: body, timeout: 10))
            return (200..<300).contains(response.status) ? nil : "The server answered \(response.status)"
        } catch { return "\(error)" }
    }
}
