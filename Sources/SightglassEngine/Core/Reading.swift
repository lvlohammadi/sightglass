/// A value with its provenance. Every number the engine hands out is one of
/// these three, so a view can never mistake "we do not know" for zero.
public enum Reading<Value: Sendable>: Sendable {
    /// Read directly from the system over a known window.
    case measured(Value)
    /// Derived or best-effort. Shown with a leading "≈".
    case estimated(Value)
    /// No trustworthy value. Shown as a dash; the reason is for hover and VoiceOver.
    case unavailable(String)

    public var value: Value? {
        switch self {
        case .measured(let v), .estimated(let v): v
        case .unavailable: nil
        }
    }

    public var isAvailable: Bool { value != nil }

    public var isEstimated: Bool {
        if case .estimated = self { true } else { false }
    }

    public var reason: String? {
        if case .unavailable(let reason) = self { reason } else { nil }
    }

    public func map<T: Sendable>(_ transform: (Value) -> T) -> Reading<T> {
        switch self {
        case .measured(let v): .measured(transform(v))
        case .estimated(let v): .estimated(transform(v))
        case .unavailable(let reason): .unavailable(reason)
        }
    }

    /// Combines two readings; the result is only as trustworthy as the weaker one.
    public func combined<Other: Sendable, T: Sendable>(
        with other: Reading<Other>, _ transform: (Value, Other) -> T
    ) -> Reading<T> {
        switch (self, other) {
        case (.unavailable(let reason), _), (_, .unavailable(let reason)):
            .unavailable(reason)
        case (.measured(let a), .measured(let b)):
            .measured(transform(a, b))
        default:
            .estimated(transform(value!, other.value!))
        }
    }
}

extension Reading: Equatable where Value: Equatable {}
extension Reading: Hashable where Value: Hashable {}

extension Reading: Codable where Value: Codable {
    private enum CodingKeys: String, CodingKey { case state, value, reason }
    private enum State: String, Codable { case measured, estimated, unavailable }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(State.self, forKey: .state) {
        case .measured: self = .measured(try c.decode(Value.self, forKey: .value))
        case .estimated: self = .estimated(try c.decode(Value.self, forKey: .value))
        case .unavailable: self = .unavailable(try c.decodeIfPresent(String.self, forKey: .reason) ?? "")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .measured(let v):
            try c.encode(State.measured, forKey: .state)
            try c.encode(v, forKey: .value)
        case .estimated(let v):
            try c.encode(State.estimated, forKey: .state)
            try c.encode(v, forKey: .value)
        case .unavailable(let reason):
            try c.encode(State.unavailable, forKey: .state)
            try c.encode(reason, forKey: .reason)
        }
    }
}
