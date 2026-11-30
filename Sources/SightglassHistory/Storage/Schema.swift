import Foundation

/// One step of the schema. Steps run in order inside one transaction each; the database's
/// `user_version` records the last step applied.
struct Migration: Sendable {
    let version: Int
    let apply: @Sendable (Connection) throws -> Void
}

enum Schema {
    /// The layout this build writes.
    static var current: Int { migrations.last?.version ?? 0 }

    static let migrations: [Migration] = [
        Migration(version: 1) { db in
            try db.execute("""
                CREATE TABLE meta(
                    key TEXT PRIMARY KEY,
                    value TEXT NOT NULL
                ) WITHOUT ROWID;

                -- Vitals series by name, with how they combine and their integer unit.
                CREATE TABLE series(
                    id INTEGER PRIMARY KEY,
                    key TEXT NOT NULL UNIQUE,
                    kind INTEGER NOT NULL,
                    unit INTEGER NOT NULL
                );

                -- Owners keep their number across launches: (kind, key) is the identity.
                CREATE TABLE owners(
                    id INTEGER PRIMARY KEY CHECK (id > 0),
                    kind TEXT NOT NULL,
                    key TEXT NOT NULL,
                    name TEXT NOT NULL,
                    bundle_path TEXT,
                    first_seen INTEGER NOT NULL,
                    last_seen INTEGER NOT NULL,
                    UNIQUE(kind, key)
                );

                -- One bucket per series, tier and start time (ms since 1970 UTC).
                -- sum/dur/n are exact integers; lo/hi are per-sample levels; hi_t is when hi happened.
                CREATE TABLE vitals(
                    series INTEGER NOT NULL,
                    level INTEGER NOT NULL,
                    t INTEGER NOT NULL,
                    sum INTEGER NOT NULL,
                    dur INTEGER NOT NULL,
                    n INTEGER NOT NULL,
                    n_est INTEGER NOT NULL,
                    lo REAL NOT NULL,
                    hi REAL NOT NULL,
                    hi_t INTEGER NOT NULL,
                    PRIMARY KEY(series, level, t)
                ) WITHOUT ROWID;

                -- One bucket per measure, tier, start time and owner.
                -- owner -1 is the measured total, 0 is "other"; total = owners + other exactly.
                CREATE TABLE usage(
                    measure INTEGER NOT NULL,
                    level INTEGER NOT NULL,
                    t INTEGER NOT NULL,
                    owner INTEGER NOT NULL,
                    sum INTEGER NOT NULL,
                    dur INTEGER NOT NULL,
                    n INTEGER NOT NULL,
                    n_est INTEGER NOT NULL,
                    hi REAL NOT NULL,
                    hi_t INTEGER NOT NULL,
                    PRIMARY KEY(measure, level, t, owner)
                ) WITHOUT ROWID;

                CREATE TABLE gaps(
                    start INTEGER NOT NULL,
                    "end" INTEGER NOT NULL,
                    reason INTEGER NOT NULL,
                    PRIMARY KEY(start, "end", reason)
                ) WITHOUT ROWID;

                CREATE TABLE markers(
                    id INTEGER PRIMARY KEY,
                    t INTEGER NOT NULL,
                    kind INTEGER NOT NULL,
                    series TEXT,
                    owner INTEGER,
                    value REAL,
                    detail TEXT NOT NULL
                );
                CREATE INDEX markers_by_time ON markers(t);
                """)
        },
        Migration(version: 2) { db in
            // Exact sums per UTC clock hour per series and per owner, kept 31 days, for baselines.
            // Filled during maintenance before roll-up trims owners out of coarse intervals.
            // subject: a series id, or 2^40 + measure code * 2^32 + owner slot.
            try db.execute("""
                CREATE TABLE hourly(
                    subject INTEGER NOT NULL,
                    hour INTEGER NOT NULL,
                    sum INTEGER NOT NULL,
                    dur INTEGER NOT NULL,
                    n INTEGER NOT NULL,
                    n_est INTEGER NOT NULL,
                    PRIMARY KEY(subject, hour)
                ) WITHOUT ROWID;
                """)
        },
    ]

    /// Indexes that speed up reads without changing the format, so they are not a migration: a
    /// build that does not know them still opens the file (the app and an older copy can share it).
    /// `owners_by_kind_seen` lets the minute's maintenance find stale process instances without
    /// reading every owner (tens of thousands after a day of per-process history).
    static func ensureIndexes(_ db: Connection) throws {
        try db.execute("CREATE INDEX IF NOT EXISTS owners_by_kind_seen ON owners(kind, last_seen)")
    }

    /// Raised when the file was written by a newer build.
    struct NewerSchema: Error {
        let found: Int
        let known: Int
    }

    /// Brings the database to the last version in `migrations`. Returns the version found.
    @discardableResult
    static func migrate(_ db: Connection, migrations: [Migration]) throws -> Int {
        let found = Int(try db.integer("PRAGMA user_version") ?? 0)
        let known = migrations.last?.version ?? 0
        guard found <= known else { throw NewerSchema(found: found, known: known) }
        for migration in migrations where migration.version > found {
            try db.transaction {
                try migration.apply(db)
                try db.execute("PRAGMA user_version = \(migration.version)")
            }
        }
        return found
    }
}
