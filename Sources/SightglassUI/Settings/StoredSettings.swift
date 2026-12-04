import Foundation
import SightglassEngine

/// Reads and writes the user's stored choices so that an update, a downgrade or a reinstall
/// keeps every choice it can read.
///
/// Swift's synthesized `Codable` fails a whole value when one key is missing or unreadable: a
/// field added in a new version, an enum case renamed or removed, a module the version does not
/// know. Before this, any of those reset all of a setting to its default, and the next save wrote
/// the default over what the user had chosen. Here:
/// - a stored value is read over its default: keys it lacks keep the default's value, and a key
///   that cannot be read falls back to the default's value for that key alone;
/// - a stored list is read element by element, each over the default element when one is given;
///   an element that still cannot be read is left out, and only it;
/// - whatever could not be read is kept, as stored, under `<key>.unreadable` (`backupKey`), so a
///   later version can recover it; it is never written over by a save.
///
/// The preferences file lives in `~/Library/Preferences/io.github.lvlohammadi.sightglass.plist`,
/// outside the app bundle (the app is not sandboxed), so replacing or reinstalling the app keeps it.
enum StoredSettings {
    /// Where the stored bytes of a value that could not be fully read are kept.
    static func backupKey(_ key: String) -> String { key + ".unreadable" }

    // MARK: Values

    /// The value stored under `key`, read over `fallback`; `fallback` when nothing is stored.
    static func value<T: Codable>(_ key: String, in defaults: UserDefaults, over fallback: T) -> T {
        guard let data = defaults.data(forKey: key) else { return fallback }
        let (value, complete) = decode(data, over: fallback)
        if !complete { keepUnreadable(data, key: key, in: defaults) }
        return value
    }

    /// `data` decoded as `T`, with missing or unreadable keys taken from `fallback`. `complete`
    /// is false when anything stored had to be replaced.
    static func decode<T: Codable>(_ data: Data, over fallback: T) -> (value: T, complete: Bool) {
        decode(data, over: fallback, onlyMissing: false) ?? (fallback, false)
    }

    /// With `onlyMissing`, only keys the stored value lacks are filled in; a stored value that is
    /// present but unreadable makes the whole read fail (`nil`), as for a list element whose
    /// identity (its metric, its module) a later version renamed: filling that in would make it a
    /// different element.
    private static func decode<T: Codable>(_ data: Data, over fallback: T, onlyMissing: Bool) -> (value: T, complete: Bool)? {
        let decoder = JSONDecoder()
        if let value = try? decoder.decode(T.self, from: data) { return (value, true) }
        guard let stored = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]),
              let base = json(fallback) else { return nil }
        var merged = overlay(stored, on: base)
        var replaced = false
        // Each pass replaces the part the decoder names with the default's; a handful is plenty.
        for _ in 0..<32 {
            guard let mergedData = try? JSONSerialization.data(withJSONObject: merged, options: [.fragmentsAllowed]) else { return nil }
            do {
                return (try decoder.decode(T.self, from: mergedData), !replaced)
            } catch let error as DecodingError {
                if onlyMissing, case .keyNotFound = error {} else if onlyMissing { return nil }
                guard let path = Self.path(of: error), let next = replace(path, in: merged, from: base), !equal(next, merged) else { return nil }
                merged = next
                replaced = true
            } catch { return nil }
        }
        return nil
    }

    // MARK: Lists and maps

    /// The list stored under `key`, element by element, each over `element` when given.
    /// `nil` when nothing is stored or the stored bytes are not a list.
    static func list<T: Codable>(_ key: String, in defaults: UserDefaults, element: T? = nil) -> [T]? {
        guard let data = defaults.data(forKey: key) else { return nil }
        guard let (values, complete) = decodeList(data, element: element) else {
            keepUnreadable(data, key: key, in: defaults)
            return nil
        }
        if !complete { keepUnreadable(data, key: key, in: defaults) }
        return values
    }

    static func decodeList<T: Codable>(_ data: Data, element: T? = nil) -> (values: [T], complete: Bool)? {
        if let values = try? JSONDecoder().decode([T].self, from: data) { return (values, true) }
        guard let array = (try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])) as? [Any] else { return nil }
        var values: [T] = []
        var complete = true
        for item in array {
            guard let one = try? JSONSerialization.data(withJSONObject: item, options: [.fragmentsAllowed]) else { complete = false; continue }
            if let element, item is [String: Any] {
                // Fields a later version added come from the default element; an element with a
                // field this version cannot read is left out.
                if let (value, _) = decode(one, over: element, onlyMissing: true) { values.append(value) } else { complete = false }
            } else if let value = try? JSONDecoder().decode(T.self, from: one) {
                values.append(value)
            } else {
                complete = false
            }
        }
        return (values, complete)
    }

    /// The map stored under `key`, entry by entry, each over `element` when given.
    /// With `repairs`, an entry is read over `element` field by field, and a list inside it loses
    /// only its unreadable elements; without, only fields it lacks are filled in.
    static func map<T: Codable>(_ key: String, in defaults: UserDefaults, element: T? = nil, repairs: Bool = false) -> [String: T]? {
        guard let data = defaults.data(forKey: key) else { return nil }
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            keepUnreadable(data, key: key, in: defaults)
            return nil
        }
        var values: [String: T] = [:]
        var complete = true
        for (name, item) in object {
            guard let one = try? JSONSerialization.data(withJSONObject: item, options: [.fragmentsAllowed]) else { complete = false; continue }
            if let value = try? JSONDecoder().decode(T.self, from: one) {
                values[name] = value
            } else if let element, let (value, whole) = decode(one, over: element, onlyMissing: !repairs) {
                values[name] = value
                complete = complete && whole
            } else {
                complete = false
            }
        }
        if !complete { keepUnreadable(data, key: key, in: defaults) }
        return values
    }

    // MARK: Writing

    /// Stores `value` under `key` as JSON.
    static func store<T: Encodable>(_ value: T, _ key: String, in defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) }
    }

    /// Keeps `data` under the backup key the first time something under `key` cannot be read;
    /// a later unreadable value does not replace the first, which is the user's older choice.
    static func keepUnreadable(_ data: Data, key: String, in defaults: UserDefaults) {
        let backup = backupKey(key)
        guard defaults.object(forKey: backup) == nil else { return }
        defaults.set(data, forKey: backup)
        defaults.set(SightglassVersion.current, forKey: backup + ".version")
    }

    // MARK: JSON

    private static func json<T: Encodable>(_ value: T) -> Any? {
        guard let data = try? JSONEncoder().encode(value) else { return nil }
        return try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
    }

    /// `stored` over `base`, one level: a key that is stored is taken whole, a key that is not comes
    /// from `base`. Not deeper: an enum with a payload is stored as an object with one key, and a
    /// deep merge would give it the default's case as well, which the decoder may pick. Fields
    /// missing deeper down are filled one at a time from the decoder's errors (`replace`).
    static func overlay(_ stored: Any, on base: Any) -> Any {
        guard let s = stored as? [String: Any], var b = base as? [String: Any] else { return stored }
        for (key, value) in s { b[key] = value }
        return b
    }

    /// The decoder's path to the failing value, keys and indexes.
    private static func path(of error: DecodingError) -> [CodingKey]? {
        switch error {
        case .keyNotFound(let key, let context): return context.codingPath + [key]
        case .typeMismatch(_, let context), .valueNotFound(_, let context), .dataCorrupted(let context): return context.codingPath
        @unknown default: return nil
        }
    }

    /// `object` with the value at `path` taken from `base`. In a list the failing element is
    /// removed: the default list's element at the same place is a different one.
    private static func replace(_ path: [CodingKey], in object: Any, from base: Any?) -> Any? {
        guard let first = path.first else { return base }
        let rest = Array(path.dropFirst())
        if let index = first.intValue, var array = object as? [Any] {
            guard array.indices.contains(index) else { return nil }
            array.remove(at: index)
            return array
        }
        guard var dict = object as? [String: Any] else { return base }
        let baseValue = (base as? [String: Any])?[first.stringValue]
        if !rest.isEmpty, let current = dict[first.stringValue], let inner = replace(rest, in: current, from: baseValue) {
            dict[first.stringValue] = inner
        } else if let baseValue {
            dict[first.stringValue] = baseValue
        } else {
            dict.removeValue(forKey: first.stringValue)
        }
        return dict
    }

    private static func equal(_ a: Any, _ b: Any) -> Bool {
        guard let x = try? JSONSerialization.data(withJSONObject: a, options: [.fragmentsAllowed, .sortedKeys]),
              let y = try? JSONSerialization.data(withJSONObject: b, options: [.fragmentsAllowed, .sortedKeys]) else { return false }
        return x == y
    }
}
