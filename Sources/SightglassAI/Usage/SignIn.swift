import Foundation

/// Which tools may use their stored sign-in to ask the vendor for exact limits.
///
/// Off for every tool unless the user turns it on (PRD 7.6 and 10, PRD 18 item 9). Turning it
/// on means: Sightglass reads the tool's stored credential (a keychain prompt), sends it to the
/// vendor's usage endpoint, which is undocumented, and never stores it.
public struct SignInOptIn: Sendable, Codable, Equatable {
    /// Tools the user explicitly allowed.
    public private(set) var allowed: Set<CodingTool>

    /// Nothing allowed: the default.
    public static let none = SignInOptIn(allowed: [])

    /// An explicit set of allowed tools.
    public init(allowed: Set<CodingTool>) { self.allowed = allowed }

    /// True only when the user allowed `tool`.
    public func permits(_ tool: CodingTool) -> Bool { allowed.contains(tool) }

    /// What turning it on for `tool` means, for the switch in Settings.
    public static func explanation(for tool: CodingTool) -> String {
        "Reads \(tool.displayName)'s stored sign-in from your keychain and sends it to \(tool.displayName)'s vendor "
            + "to ask for your exact limits. The endpoint is not documented. Sightglass never stores the sign-in."
    }
}

/// Exact limits from the vendor, through the tool's stored sign-in.
///
/// Sightglass ships no implementation: the hook exists so one can be added per tool behind
/// `SignInOptIn`. An implementation must not be called against a real account in tests.
public protocol SignInLimitSource: Sendable {
    /// The tool this source asks about.
    var tool: CodingTool { get }
    /// Limit windows as the vendor reports them, read at `now`.
    func exactLimits(now: Date) async throws -> [LimitWindow]
}

/// The only way a `SignInLimitSource` is called: checks the opt-in first, every time.
public struct SignInGate: Sendable {
    /// The user's choices.
    public var optIn: SignInOptIn
    /// Sources keyed by tool; none are registered by default.
    public var sources: [CodingTool: any SignInLimitSource]

    /// A gate; with the defaults nothing can ever be called.
    public init(optIn: SignInOptIn = .none, sources: [CodingTool: any SignInLimitSource] = [:]) {
        self.optIn = optIn; self.sources = sources
    }

    /// Why the gate did not call a source.
    public enum Outcome: Sendable {
        /// The user has not allowed it for this tool.
        case notAllowed
        /// Allowed, but no source exists for this tool.
        case noSource
        /// Called; the vendor's answer.
        case limits([LimitWindow])
        /// Called and failed.
        case failed(String)
    }

    /// Calls the source for `tool` only when the user allowed it.
    public func limits(for tool: CodingTool, now: Date) async -> Outcome {
        guard optIn.permits(tool) else { return .notAllowed }
        guard let source = sources[tool] else { return .noSource }
        do { return .limits(try await source.exactLimits(now: now)) } catch { return .failed(String(describing: error)) }
    }
}
