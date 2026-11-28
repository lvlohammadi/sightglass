import Foundation

/// Read-only access to Sightglass's JSON without using the engine's own decoder, so a
/// mistake in its encoding is not hidden by decoding with the same types.
public struct JSONValue: @unchecked Sendable {
    public let raw: Any?
    public init(_ raw: Any?) { self.raw = raw }

    public static func parse(_ text: String) -> JSONValue? {
        guard let data = text.data(using: .utf8), let any = try? JSONSerialization.jsonObject(with: data) else { return nil }
        return JSONValue(any)
    }

    public subscript(_ key: String) -> JSONValue { JSONValue((raw as? [String: Any])?[key]) }
    public subscript(_ index: Int) -> JSONValue {
        guard let a = raw as? [Any], index >= 0, index < a.count else { return JSONValue(nil) }
        return JSONValue(a[index])
    }

    public var array: [JSONValue] { (raw as? [Any])?.map(JSONValue.init) ?? [] }
    public var double: Double? { (raw as? NSNumber)?.doubleValue }
    public var string: String? { raw as? String }
    public var bool: Bool? { (raw as? NSNumber)?.boolValue }
    public var isNull: Bool { raw == nil || raw is NSNull }

    /// A `Reading`: {"state": "measured" | "estimated" | "unavailable", "value": ..., "reason": ...}.
    public var state: String? { self["state"].string }
    /// The value of a measured or estimated reading; nil when unavailable.
    public var reading: Double? { state == "unavailable" ? nil : self["value"].double }
    public var readingString: String? { state == "unavailable" ? nil : self["value"].string }
    public var readingBool: Bool? { state == "unavailable" ? nil : self["value"].bool }
}
