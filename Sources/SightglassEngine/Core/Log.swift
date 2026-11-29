import os

/// Sightglass's log: errors and state changes only, one category per module, in the
/// unified log under the subsystem `io.github.lvlohammadi.sightglass`. Read it with
/// `log show --predicate 'subsystem == "io.github.lvlohammadi.sightglass"' --last 1h`, or
/// with Settings › About › Copy diagnostics.
///
/// Rules for every message: no measurements, no process or app names, no file paths, no
/// host names or addresses. Values that are always safe (versions, counts, states) are
/// marked `.public`; anything else stays private, which the system log redacts.
public enum Log {
    public static let subsystem = "io.github.lvlohammadi.sightglass"

    public static let app = Logger(subsystem: subsystem, category: "app")
    public static let engine = Logger(subsystem: subsystem, category: "engine")
    public static let history = Logger(subsystem: subsystem, category: "history")
    public static let stores = Logger(subsystem: subsystem, category: "stores")
    public static let menuBar = Logger(subsystem: subsystem, category: "menu-bar")
    public static let settings = Logger(subsystem: subsystem, category: "settings")
    public static let permissions = Logger(subsystem: subsystem, category: "permissions")
    public static let updates = Logger(subsystem: subsystem, category: "updates")
    public static let helper = Logger(subsystem: subsystem, category: "helper")

    /// Every category, for the diagnostics copy.
    public static let categories = ["app", "engine", "history", "stores", "menu-bar", "settings", "permissions", "updates", "helper"]
}
