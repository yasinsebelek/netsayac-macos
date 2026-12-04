import Foundation
import SQLite3

public enum UsageDatabaseError: Error, LocalizedError {
    case openFailed(String)
    case prepareFailed(String)
    case executeFailed(String)

    public var errorDescription: String? {
        switch self {
        case .openFailed(let msg): return "Veritabanı açılamadı: \(msg)"
        case .prepareFailed(let msg): return "SQL sorgusu hazırlanamadı: \(msg)"
        case .executeFailed(let msg): return "SQL işlemi başarısız: \(msg)"
        }
    }
}

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// Thread-safe, crash-resilient local SQLite3 database (`WAL` mode) storing all network usage history.
/// Default path: `~/Library/Application Support/NetSayac/usage.sqlite`.
public final class UsageDatabase: @unchecked Sendable {
    public let databaseURL: URL
    private let lock = NSLock()
    private var db: OpaquePointer?

    public static func defaultDatabaseURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return appSupport
            .appendingPathComponent("NetSayac", isDirectory: true)
            .appendingPathComponent("usage.sqlite")
    }

    public init(url: URL = UsageDatabase.defaultDatabaseURL()) throws {
        self.databaseURL = url
        let parentDir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)

        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX
        if sqlite3_open_v2(url.path, &handle, flags, nil) != SQLITE_OK {
            let msg = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "Unknown error"
            sqlite3_close(handle)
            throw UsageDatabaseError.openFailed(msg)
        }
        self.db = handle
        try configureAndMigrate()
    }

    deinit {
        close()
    }

    public func close() {
        lock.lock()
        defer { lock.unlock() }
        if let db {
            sqlite3_wal_checkpoint_v2(db, nil, SQLITE_CHECKPOINT_TRUNCATE, nil, nil)
            sqlite3_close_v2(db)
            self.db = nil
        }
    }

    /// Forces WAL checkpoint to disk (called before macOS sleep / shutdown / app termination).
    public func flushToDisk() {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return }
        sqlite3_wal_checkpoint_v2(db, nil, SQLITE_CHECKPOINT_PASSIVE, nil, nil)
    }

    private func configureAndMigrate() throws {
        lock.lock()
        defer { lock.unlock() }
        try execUnlocked("PRAGMA journal_mode = WAL;")
        try execUnlocked("PRAGMA synchronous = NORMAL;")
        try execUnlocked("PRAGMA busy_timeout = 5000;")
        try execUnlocked("PRAGMA foreign_keys = ON;")

        try execUnlocked("""
        CREATE TABLE IF NOT EXISTS daily_usage (
            date TEXT PRIMARY KEY,
            bytes_in INTEGER NOT NULL DEFAULT 0,
            bytes_out INTEGER NOT NULL DEFAULT 0,
            updated_at REAL NOT NULL DEFAULT 0
        );
        """)

        try execUnlocked("""
        CREATE TABLE IF NOT EXISTS interface_daily_usage (
            date TEXT NOT NULL,
            interface_name TEXT NOT NULL,
            bytes_in INTEGER NOT NULL DEFAULT 0,
            bytes_out INTEGER NOT NULL DEFAULT 0,
            PRIMARY KEY (date, interface_name)
        );
        """)

        try execUnlocked("""
        CREATE TABLE IF NOT EXISTS interface_checkpoints (
            interface_name TEXT PRIMARY KEY,
            last_bytes_in INTEGER NOT NULL DEFAULT 0,
            last_bytes_out INTEGER NOT NULL DEFAULT 0,
            boot_time_sec INTEGER NOT NULL DEFAULT 0,
            updated_at REAL NOT NULL DEFAULT 0
        );
        """)

        try execUnlocked("""
        CREATE TABLE IF NOT EXISTS app_daily_usage (
            date TEXT NOT NULL,
            app_key TEXT NOT NULL,
            display_name TEXT NOT NULL,
            bundle_path TEXT,
            bytes_in INTEGER NOT NULL DEFAULT 0,
            bytes_out INTEGER NOT NULL DEFAULT 0,
            PRIMARY KEY (date, app_key)
        );
        """)

        try execUnlocked("""
        CREATE INDEX IF NOT EXISTS idx_app_daily_date ON app_daily_usage(date);
        """)

        try execUnlocked("""
        CREATE TABLE IF NOT EXISTS metadata (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL
        );
        """)
    }

    // MARK: - Traffic Recording (Atomic Transaction)

    /// Atomically persists a traffic delta (daily total + per-interface breakdown) and updates interface checkpoints.
    public func recordTrafficDelta(
        dateKey: String,
        delta: TrafficDelta,
        checkpoints: [String: InterfaceCheckpoint],
        now: Date = Date()
    ) throws {
        lock.lock()
        defer { lock.unlock() }

        try execUnlocked("BEGIN IMMEDIATE TRANSACTION;")
        do {
            let ts = now.timeIntervalSince1970

            if delta.bytesIn > 0 || delta.bytesOut > 0 {
                let sql = """
                INSERT INTO daily_usage (date, bytes_in, bytes_out, updated_at)
                VALUES (?, ?, ?, ?)
                ON CONFLICT(date) DO UPDATE SET
                    bytes_in = bytes_in + excluded.bytes_in,
                    bytes_out = bytes_out + excluded.bytes_out,
                    updated_at = excluded.updated_at;
                """
                let stmt = try prepareUnlocked(sql)
                defer { sqlite3_finalize(stmt) }
                bindText(stmt, 1, dateKey)
                bindUInt64(stmt, 2, delta.bytesIn)
                bindUInt64(stmt, 3, delta.bytesOut)
                sqlite3_bind_double(stmt, 4, ts)
                try stepDoneUnlocked(stmt)

                if !delta.perInterface.isEmpty {
                    let ifSql = """
                    INSERT INTO interface_daily_usage (date, interface_name, bytes_in, bytes_out)
                    VALUES (?, ?, ?, ?)
                    ON CONFLICT(date, interface_name) DO UPDATE SET
                        bytes_in = bytes_in + excluded.bytes_in,
                        bytes_out = bytes_out + excluded.bytes_out;
                    """
                    let ifStmt = try prepareUnlocked(ifSql)
                    defer { sqlite3_finalize(ifStmt) }

                    for (ifName, counts) in delta.perInterface {
                        sqlite3_reset(ifStmt)
                        sqlite3_clear_bindings(ifStmt)
                        bindText(ifStmt, 1, dateKey)
                        bindText(ifStmt, 2, ifName)
                        bindUInt64(ifStmt, 3, counts.bytesIn)
                        bindUInt64(ifStmt, 4, counts.bytesOut)
                        try stepDoneUnlocked(ifStmt)
                    }
                }
            }

            if !checkpoints.isEmpty {
                let cpSql = """
                INSERT INTO interface_checkpoints (interface_name, last_bytes_in, last_bytes_out, boot_time_sec, updated_at)
                VALUES (?, ?, ?, ?, ?)
                ON CONFLICT(interface_name) DO UPDATE SET
                    last_bytes_in = excluded.last_bytes_in,
                    last_bytes_out = excluded.last_bytes_out,
                    boot_time_sec = excluded.boot_time_sec,
                    updated_at = excluded.updated_at;
                """
                let cpStmt = try prepareUnlocked(cpSql)
                defer { sqlite3_finalize(cpStmt) }

                for cp in checkpoints.values {
                    sqlite3_reset(cpStmt)
                    sqlite3_clear_bindings(cpStmt)
                    bindText(cpStmt, 1, cp.interfaceName)
                    bindUInt64(cpStmt, 2, cp.lastBytesIn)
                    bindUInt64(cpStmt, 3, cp.lastBytesOut)
                    sqlite3_bind_int64(cpStmt, 4, cp.bootTimeSec)
                    sqlite3_bind_double(cpStmt, 5, cp.updatedAt.timeIntervalSince1970)
                    try stepDoneUnlocked(cpStmt)
                }
            }

            try execUnlocked("COMMIT;")
        } catch {
            _ = try? execUnlocked("ROLLBACK;")
            throw error
        }
    }

    /// Atomically persists a batch of per-application usage deltas for a given day.
    public func recordAppDeltas(
        dateKey: String,
        records: [AppUsageRecord]
    ) throws {
        guard !records.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }

        try execUnlocked("BEGIN IMMEDIATE TRANSACTION;")
        do {
            let sql = """
            INSERT INTO app_daily_usage (date, app_key, display_name, bundle_path, bytes_in, bytes_out)
            VALUES (?, ?, ?, ?, ?, ?)
            ON CONFLICT(date, app_key) DO UPDATE SET
                display_name = excluded.display_name,
                bundle_path = COALESCE(excluded.bundle_path, app_daily_usage.bundle_path),
                bytes_in = bytes_in + excluded.bytes_in,
                bytes_out = bytes_out + excluded.bytes_out;
            """
            let stmt = try prepareUnlocked(sql)
            defer { sqlite3_finalize(stmt) }

            for rec in records where rec.bytesIn > 0 || rec.bytesOut > 0 {
                sqlite3_reset(stmt)
                sqlite3_clear_bindings(stmt)
                bindText(stmt, 1, dateKey)
                bindText(stmt, 2, rec.appKey)
                bindText(stmt, 3, rec.displayName)
                if let bundlePath = rec.bundlePath {
                    bindText(stmt, 4, bundlePath)
                } else {
                    sqlite3_bind_null(stmt, 4)
                }
                bindUInt64(stmt, 5, rec.bytesIn)
                bindUInt64(stmt, 6, rec.bytesOut)
                try stepDoneUnlocked(stmt)
            }

            try execUnlocked("COMMIT;")
        } catch {
            _ = try? execUnlocked("ROLLBACK;")
            throw error
        }
    }

    // MARK: - Queries

    public func loadInterfaceCheckpoints() throws -> [String: InterfaceCheckpoint] {
        lock.lock()
        defer { lock.unlock() }

        let sql = "SELECT interface_name, last_bytes_in, last_bytes_out, boot_time_sec, updated_at FROM interface_checkpoints;"
        let stmt = try prepareUnlocked(sql)
        defer { sqlite3_finalize(stmt) }

        var result: [String: InterfaceCheckpoint] = [:]
        while sqlite3_step(stmt) == SQLITE_ROW {
            let name = columnText(stmt, 0)
            let bytesIn = columnUInt64(stmt, 1)
            let bytesOut = columnUInt64(stmt, 2)
            let bootTime = sqlite3_column_int64(stmt, 3)
            let updatedAt = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 4))
            result[name] = InterfaceCheckpoint(
                interfaceName: name,
                lastBytesIn: bytesIn,
                lastBytesOut: bytesOut,
                bootTimeSec: bootTime,
                updatedAt: updatedAt
            )
        }
        return result
    }

    public func fetchDailyUsage(for dateKey: String) throws -> DailyUsageRecord {
        lock.lock()
        defer { lock.unlock() }

        let sql = "SELECT bytes_in, bytes_out FROM daily_usage WHERE date = ?;"
        let stmt = try prepareUnlocked(sql)
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, dateKey)

        if sqlite3_step(stmt) == SQLITE_ROW {
            return DailyUsageRecord(
                dateKey: dateKey,
                bytesIn: columnUInt64(stmt, 0),
                bytesOut: columnUInt64(stmt, 1)
            )
        }
        return DailyUsageRecord(dateKey: dateKey, bytesIn: 0, bytesOut: 0)
    }

    /// Returns daily usage records within an inclusive date range (`startDateKey`...`endDateKey`), ordered ascending.
    public func fetchDailyUsage(from startDateKey: String, to endDateKey: String) throws -> [DailyUsageRecord] {
        lock.lock()
        defer { lock.unlock() }

        let sql = """
        SELECT date, bytes_in, bytes_out
        FROM daily_usage
        WHERE date >= ? AND date <= ?
        ORDER BY date ASC;
        """
        let stmt = try prepareUnlocked(sql)
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, startDateKey)
        bindText(stmt, 2, endDateKey)

        var records: [DailyUsageRecord] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            records.append(
                DailyUsageRecord(
                    dateKey: columnText(stmt, 0),
                    bytesIn: columnUInt64(stmt, 1),
                    bytesOut: columnUInt64(stmt, 2)
                )
            )
        }
        return records
    }

    /// Returns monthly aggregated totals across all recorded history (`YYYY-MM`), ordered newest first.
    public func fetchMonthlySummaries(limit: Int = 24) throws -> [MonthlyUsageRecord] {
        lock.lock()
        defer { lock.unlock() }

        let sql = """
        SELECT substr(date, 1, 7) AS month_key,
               SUM(bytes_in) AS total_in,
               SUM(bytes_out) AS total_out,
               COUNT(*) AS active_days
        FROM daily_usage
        GROUP BY month_key
        ORDER BY month_key DESC
        LIMIT ?;
        """
        let stmt = try prepareUnlocked(sql)
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int(stmt, 1, Int32(limit))

        var records: [MonthlyUsageRecord] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            records.append(
                MonthlyUsageRecord(
                    monthKey: columnText(stmt, 0),
                    bytesIn: columnUInt64(stmt, 1),
                    bytesOut: columnUInt64(stmt, 2),
                    activeDays: Int(sqlite3_column_int(stmt, 3))
                )
            )
        }
        return records
    }

    /// Returns per-application usage aggregated across an inclusive date range, ordered by total bytes descending.
    public func fetchAppUsage(from startDateKey: String, to endDateKey: String) throws -> [AppUsageRecord] {
        lock.lock()
        defer { lock.unlock() }

        let sql = """
        SELECT app_key,
               MAX(display_name) AS name,
               MAX(bundle_path) AS bpath,
               SUM(bytes_in) AS total_in,
               SUM(bytes_out) AS total_out
        FROM app_daily_usage
        WHERE date >= ? AND date <= ?
        GROUP BY app_key
        ORDER BY (SUM(bytes_in) + SUM(bytes_out)) DESC;
        """
        let stmt = try prepareUnlocked(sql)
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, startDateKey)
        bindText(stmt, 2, endDateKey)

        var records: [AppUsageRecord] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let bpath: String? = sqlite3_column_type(stmt, 2) == SQLITE_NULL ? nil : columnText(stmt, 2)
            records.append(
                AppUsageRecord(
                    appKey: columnText(stmt, 0),
                    displayName: columnText(stmt, 1),
                    bundlePath: bpath,
                    bytesIn: columnUInt64(stmt, 3),
                    bytesOut: columnUInt64(stmt, 4)
                )
            )
        }
        return records
    }

    /// Returns all-time cumulative download and upload totals.
    public func fetchAllTimeTotals() throws -> (bytesIn: UInt64, bytesOut: UInt64, trackedDays: Int) {
        lock.lock()
        defer { lock.unlock() }

        let sql = "SELECT COALESCE(SUM(bytes_in), 0), COALESCE(SUM(bytes_out), 0), COUNT(*) FROM daily_usage;"
        let stmt = try prepareUnlocked(sql)
        defer { sqlite3_finalize(stmt) }

        if sqlite3_step(stmt) == SQLITE_ROW {
            return (
                columnUInt64(stmt, 0),
                columnUInt64(stmt, 1),
                Int(sqlite3_column_int(stmt, 2))
            )
        }
        return (0, 0, 0)
    }

    // MARK: - Settings & Metadata

    public func saveSettings(_ settings: AppSettings) throws {
        let data = try JSONEncoder().encode(settings)
        guard let json = String(data: data, encoding: .utf8) else { return }
        try setMetadata(key: "app_settings", value: json)
    }

    public func loadSettings() throws -> AppSettings {
        guard let json = try getMetadata(key: "app_settings"),
              let data = json.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) else {
            return .default
        }
        return decoded
    }

    public func setMetadata(key: String, value: String) throws {
        lock.lock()
        defer { lock.unlock() }

        let sql = """
        INSERT INTO metadata (key, value) VALUES (?, ?)
        ON CONFLICT(key) DO UPDATE SET value = excluded.value;
        """
        let stmt = try prepareUnlocked(sql)
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, key)
        bindText(stmt, 2, value)
        try stepDoneUnlocked(stmt)
    }

    public func getMetadata(key: String) throws -> String? {
        lock.lock()
        defer { lock.unlock() }

        let sql = "SELECT value FROM metadata WHERE key = ?;"
        let stmt = try prepareUnlocked(sql)
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, key)

        if sqlite3_step(stmt) == SQLITE_ROW {
            return columnText(stmt, 0)
        }
        return nil
    }

    /// Clears all historical usage tables while preserving user settings.
    public func resetUsageHistory() throws {
        lock.lock()
        defer { lock.unlock() }

        try execUnlocked("BEGIN IMMEDIATE TRANSACTION;")
        do {
            try execUnlocked("DELETE FROM daily_usage;")
            try execUnlocked("DELETE FROM interface_daily_usage;")
            try execUnlocked("DELETE FROM app_daily_usage;")
            try execUnlocked("DELETE FROM interface_checkpoints;")
            try execUnlocked("COMMIT;")
        } catch {
            _ = try? execUnlocked("ROLLBACK;")
            throw error
        }
    }

    // MARK: - Low-level SQLite Helpers

    private func execUnlocked(_ sql: String) throws {
        guard let db else { throw UsageDatabaseError.executeFailed("Veritabanı kapalı") }
        var errPtr: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(db, sql, nil, nil, &errPtr) != SQLITE_OK {
            let msg = errPtr.map { String(cString: $0) } ?? String(cString: sqlite3_errmsg(db))
            sqlite3_free(errPtr)
            throw UsageDatabaseError.executeFailed(msg)
        }
    }

    private func prepareUnlocked(_ sql: String) throws -> OpaquePointer {
        guard let db else { throw UsageDatabaseError.prepareFailed("Veritabanı kapalı") }
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) != SQLITE_OK || stmt == nil {
            let msg = String(cString: sqlite3_errmsg(db))
            throw UsageDatabaseError.prepareFailed(msg)
        }
        return stmt!
    }

    private func stepDoneUnlocked(_ stmt: OpaquePointer) throws {
        let rc = sqlite3_step(stmt)
        guard rc == SQLITE_DONE else {
            let msg = db.map { String(cString: sqlite3_errmsg($0)) } ?? "SQLite error \(rc)"
            throw UsageDatabaseError.executeFailed(msg)
        }
    }

    private func bindText(_ stmt: OpaquePointer, _ index: Int32, _ value: String) {
        sqlite3_bind_text(stmt, index, value, -1, sqliteTransient)
    }

    private func bindUInt64(_ stmt: OpaquePointer, _ index: Int32, _ value: UInt64) {
        let clamped = Int64(min(value, UInt64(Int64.max)))
        sqlite3_bind_int64(stmt, index, clamped)
    }

    private func columnText(_ stmt: OpaquePointer, _ index: Int32) -> String {
        guard let cStr = sqlite3_column_text(stmt, index) else { return "" }
        return String(cString: cStr)
    }

    private func columnUInt64(_ stmt: OpaquePointer, _ index: Int32) -> UInt64 {
        let val = sqlite3_column_int64(stmt, index)
        return val > 0 ? UInt64(val) : 0
    }
}
