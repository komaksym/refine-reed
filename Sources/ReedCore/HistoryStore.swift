import Foundation
import SQLite3

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

public enum HistoryStoreError: Error, Equatable {
    case open(String)
    case sqlite(String)
    case corruptData

    public var message: String {
        switch self {
        case .open(let detail): return "Could not open local history. \(detail)"
        case .sqlite(let detail): return "Local history error. \(detail)"
        case .corruptData: return "Local history contains an unreadable row."
        }
    }
}

public struct AcceptedCorrection: Equatable, Sendable, Identifiable {
    public let id: Int64
    public let timestamp: Date
    public let original: String
    public let suggestion: String
    public let explanation: String
    public let category: MistakeCategory
    public let edits: [SelectiveEdit]
    public let appBundleID: String?
    public let language: ProofreadingLanguage

    public init(
        id: Int64 = 0,
        timestamp: Date,
        original: String,
        suggestion: String,
        explanation: String,
        category: MistakeCategory,
        edits: [SelectiveEdit],
        appBundleID: String? = nil,
        language: ProofreadingLanguage = .polish
    ) {
        self.id = id
        self.timestamp = timestamp
        self.original = original
        self.suggestion = suggestion
        self.explanation = explanation
        self.category = category
        self.edits = edits
        self.appBundleID = appBundleID
        self.language = language
    }
}

public enum SearchNormalizer {
    public static func fold(_ text: String) -> String {
        PolishTextNormalizer.fold(text)
    }
}

/// Local SQLite store for accepted Correction History and Weekly Coaching Reports.
public final class HistoryStore: @unchecked Sendable {
    private let lock = NSLock()
    private let path: String
    private var database: OpaquePointer?

    public init(path: String) throws {
        self.path = path
        if !Self.isInMemory(path) {
            try Self.preparePrivateDirectory(for: path)
            try Self.preparePrivateDatabaseFile(at: path)
        }
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        let code = sqlite3_open_v2(path, &handle, flags, nil)
        guard code == SQLITE_OK, let handle else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "Unknown SQLite error"
            if let handle { sqlite3_close(handle) }
            throw HistoryStoreError.open(message)
        }
        database = handle
        sqlite3_busy_timeout(handle, 1_000)
        try migrate()
        try enforceFilePermissions()
    }

    public convenience init(url: URL) throws {
        try self.init(path: url.path)
    }

    public static func defaultURL() throws -> URL {
        let base = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let directory = base.appendingPathComponent("RefineReed", isDirectory: true)
        try preparePrivateDirectory(for: directory.appendingPathComponent("history.sqlite").path)
        return directory.appendingPathComponent("history.sqlite")
    }

    private static func isInMemory(_ path: String) -> Bool {
        path == ":memory:" || path.isEmpty
    }

    private static func preparePrivateDirectory(for databasePath: String) throws {
        let directory = URL(fileURLWithPath: databasePath).deletingLastPathComponent()
        let directoryPath = directory.path
        let normalized = directory.standardizedFileURL.path
        guard !directoryPath.isEmpty, directoryPath != ".", normalized != "/" else { return }

        let fileManager = FileManager.default
        if !fileManager.fileExists(atPath: directoryPath) {
            do {
                try fileManager.createDirectory(
                    at: directory,
                    withIntermediateDirectories: true,
                    attributes: [.posixPermissions: NSNumber(value: 0o700)]
                )
            } catch {
                throw HistoryStoreError.open("Could not create the local history folder.")
            }
        }

        let sharedRoots: Set<String> = [
            "/tmp",
            "/private/tmp",
            "/var/folders",
            fileManager.temporaryDirectory.standardizedFileURL.path,
            NSHomeDirectory(),
        ]
        guard !sharedRoots.contains(normalized) else { return }
        do {
            try fileManager.setAttributes(
                [.posixPermissions: NSNumber(value: 0o700)],
                ofItemAtPath: directoryPath
            )
        } catch {
            throw HistoryStoreError.open("Could not secure the local history folder.")
        }
    }

    private static func preparePrivateDatabaseFile(at path: String) throws {
        let fileManager = FileManager.default
        if !fileManager.fileExists(atPath: path) {
            let created = fileManager.createFile(
                atPath: path,
                contents: nil,
                attributes: [.posixPermissions: NSNumber(value: 0o600)]
            )
            guard created else {
                throw HistoryStoreError.open("Could not create the local history file.")
            }
        }
        do {
            try fileManager.setAttributes(
                [.posixPermissions: NSNumber(value: 0o600)],
                ofItemAtPath: path
            )
        } catch {
            throw HistoryStoreError.open("Could not secure the local history file.")
        }
    }

    private func enforceFilePermissions() throws {
        guard !Self.isInMemory(path) else { return }
        let fileManager = FileManager.default
        for suffix in ["", "-wal", "-shm"] {
            let filePath = path + suffix
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: filePath, isDirectory: &isDirectory), !isDirectory.boolValue else {
                continue
            }
            do {
                try fileManager.setAttributes(
                    [.posixPermissions: NSNumber(value: 0o600)],
                    ofItemAtPath: filePath
                )
            } catch {
                throw HistoryStoreError.open("Could not secure local history files.")
            }
        }
    }

    deinit {
        lock.lock()
        if let database { sqlite3_close(database) }
        database = nil
        lock.unlock()
    }

    private func withLock<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }

    private func migrate() throws {
        try withLock {
            let sql = """
                PRAGMA journal_mode = WAL;
                PRAGMA secure_delete = ON;
                CREATE TABLE IF NOT EXISTS corrections (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    created_at REAL NOT NULL,
                    original TEXT NOT NULL,
                    suggestion TEXT NOT NULL,
                    explanation TEXT NOT NULL,
                    category TEXT NOT NULL,
                    edits_json TEXT NOT NULL,
                    app_bundle_id TEXT,
                    search_text TEXT NOT NULL,
                    language TEXT NOT NULL DEFAULT 'polish'
                );
                CREATE INDEX IF NOT EXISTS idx_corrections_created_at ON corrections(created_at);
                CREATE TABLE IF NOT EXISTS coaching_reports (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    generated_at REAL NOT NULL,
                    period_start REAL NOT NULL,
                    period_end REAL NOT NULL,
                    trigger TEXT NOT NULL,
                    content_json TEXT NOT NULL,
                    language TEXT NOT NULL DEFAULT 'polish'
                );
                CREATE INDEX IF NOT EXISTS idx_reports_generated_at ON coaching_reports(generated_at);
                CREATE TABLE IF NOT EXISTS activity_events (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    created_at REAL NOT NULL,
                    metric TEXT NOT NULL,
                    count INTEGER NOT NULL,
                    language TEXT NOT NULL DEFAULT 'polish'
                );
                CREATE INDEX IF NOT EXISTS idx_activity_events_created_at ON activity_events(created_at);
                """
            try execLocked(sql)
            try ensureLanguageColumn(on: "corrections")
            try ensureLanguageColumn(on: "coaching_reports")
            try ensureLanguageColumn(on: "activity_events")
            try execLocked(
                """
                CREATE INDEX IF NOT EXISTS idx_corrections_language ON corrections(language);
                CREATE INDEX IF NOT EXISTS idx_reports_language ON coaching_reports(language);
                CREATE INDEX IF NOT EXISTS idx_activity_events_language ON activity_events(language);
                PRAGMA user_version = 3;
                """
            )
        }
    }

    private func ensureLanguageColumn(on table: String) throws {
        guard !tableHasColumn(table: table, column: "language") else { return }
        try execLocked("ALTER TABLE \(table) ADD COLUMN language TEXT NOT NULL DEFAULT 'polish';")
    }

    private func tableHasColumn(table: String, column: String) -> Bool {
        guard let statement = try? prepareLocked("PRAGMA table_info(\(table));") else {
            return false
        }
        defer { sqlite3_finalize(statement) }
        while sqlite3_step(statement) == SQLITE_ROW {
            if columnString(statement, 1) == column { return true }
        }
        return false
    }

    private func execLocked(_ sql: String) throws {
        guard let database else { throw HistoryStoreError.sqlite("Database is closed.") }
        var errorPointer: UnsafeMutablePointer<CChar>?
        let code = sqlite3_exec(database, sql, nil, nil, &errorPointer)
        if code != SQLITE_OK {
            let message = errorPointer.map { String(cString: $0) } ?? String(cString: sqlite3_errmsg(database))
            if let errorPointer { sqlite3_free(errorPointer) }
            throw HistoryStoreError.sqlite(message)
        }
    }

    private func prepareLocked(_ sql: String) throws -> OpaquePointer {
        guard let database else { throw HistoryStoreError.sqlite("Database is closed.") }
        var statement: OpaquePointer?
        let code = sqlite3_prepare_v2(database, sql, -1, &statement, nil)
        guard code == SQLITE_OK, let statement else {
            throw HistoryStoreError.sqlite(String(cString: sqlite3_errmsg(database)))
        }
        return statement
    }

    private func bind(_ text: String, to statement: OpaquePointer, index: Int32) {
        text.withCString { pointer in
            _ = sqlite3_bind_text(statement, index, pointer, -1, sqliteTransient)
        }
    }

    private func columnString(_ statement: OpaquePointer, _ index: Int32) -> String {
        guard let raw = sqlite3_column_text(statement, index) else { return "" }
        return String(cString: raw)
    }

    private func checkDone(_ code: Int32, database: OpaquePointer?) throws {
        guard code == SQLITE_DONE else {
            let message = database.map { String(cString: sqlite3_errmsg($0)) } ?? "SQLite step failed"
            throw HistoryStoreError.sqlite(message)
        }
    }

    @discardableResult
    public func recordAccepted(
        original: String,
        suggestion: String,
        explanation: String,
        category: MistakeCategory,
        edits: [SelectiveEdit],
        appBundleID: String? = nil,
        language: ProofreadingLanguage = .polish,
        at timestamp: Date = Date()
    ) throws -> Int64 {
        try withLock {
            let editsData = try JSONEncoder().encode(edits)
            let editsJSON = String(data: editsData, encoding: .utf8) ?? "[]"
            let searchText = SearchNormalizer.fold([original, suggestion, explanation].joined(separator: "\n"))
            let statement = try prepareLocked(
                """
                INSERT INTO corrections
                (created_at, original, suggestion, explanation, category, edits_json, app_bundle_id, search_text, language)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);
                """
            )
            defer { sqlite3_finalize(statement) }
            sqlite3_bind_double(statement, 1, timestamp.timeIntervalSince1970)
            bind(original, to: statement, index: 2)
            bind(suggestion, to: statement, index: 3)
            bind(explanation, to: statement, index: 4)
            bind(category.rawValue, to: statement, index: 5)
            bind(editsJSON, to: statement, index: 6)
            if let appBundleID {
                bind(appBundleID, to: statement, index: 7)
            } else {
                sqlite3_bind_null(statement, 7)
            }
            bind(searchText, to: statement, index: 8)
            bind(language.rawValue, to: statement, index: 9)
            try checkDone(sqlite3_step(statement), database: database)
            let rowID = sqlite3_last_insert_rowid(database)
            try enforceFilePermissions()
            return rowID
        }
    }

    public func fetchCorrections(
        search: String? = nil,
        range: InsightRange = .allTime,
        language: ProofreadingLanguage? = nil,
        now: Date = Date(),
        calendar: Calendar = .current
    ) throws -> [AcceptedCorrection] {
        try withLock {
            var sql = """
                SELECT id, created_at, original, suggestion, explanation, category, edits_json, app_bundle_id, language
                FROM corrections
                WHERE 1 = 1
                """
            var textArgs: [String] = []
            var realArgs: [Double] = []

            if let start = range.windowStart(now: now, calendar: calendar) {
                sql += " AND created_at >= ?"
                realArgs.append(start.timeIntervalSince1970)
            }

            if let language {
                sql += " AND language = ?"
                textArgs.append(language.rawValue)
            }

            if let search {
                let folded = SearchNormalizer.fold(search).trimmingCharacters(in: .whitespacesAndNewlines)
                if !folded.isEmpty {
                    sql += " AND search_text LIKE ? ESCAPE '\\'"
                    textArgs.append("%\(Self.escapeLike(folded))%")
                }
            }
            sql += " ORDER BY created_at DESC, id DESC;"

            let statement = try prepareLocked(sql)
            defer { sqlite3_finalize(statement) }
            var realIndex: Int32 = 1
            for value in realArgs {
                sqlite3_bind_double(statement, realIndex, value)
                realIndex += 1
            }
            var textIndex = realIndex
            for value in textArgs {
                bind(value, to: statement, index: textIndex)
                textIndex += 1
            }

            var results: [AcceptedCorrection] = []
            while true {
                let code = sqlite3_step(statement)
                if code == SQLITE_ROW {
                    let id = sqlite3_column_int64(statement, 0)
                    let timestamp = Date(timeIntervalSince1970: sqlite3_column_double(statement, 1))
                    let original = columnString(statement, 2)
                    let suggestion = columnString(statement, 3)
                    let explanation = columnString(statement, 4)
                    let categoryRaw = columnString(statement, 5)
                    let editsJSON = columnString(statement, 6)
                    guard let category = MistakeCategory(rawValue: categoryRaw),
                        let editsData = editsJSON.data(using: .utf8),
                        let edits = try? JSONDecoder().decode([SelectiveEdit].self, from: editsData)
                    else {
                        throw HistoryStoreError.corruptData
                    }
                    let bundleID: String?
                    if sqlite3_column_type(statement, 7) == SQLITE_NULL {
                        bundleID = nil
                    } else {
                        bundleID = columnString(statement, 7)
                    }
                    let rowLanguage = ProofreadingLanguage(rawValue: columnString(statement, 8)) ?? .polish
                    results.append(
                        AcceptedCorrection(
                            id: id,
                            timestamp: timestamp,
                            original: original,
                            suggestion: suggestion,
                            explanation: explanation,
                            category: category,
                            edits: edits,
                            appBundleID: bundleID,
                            language: rowLanguage
                        )
                    )
                } else if code == SQLITE_DONE {
                    break
                } else {
                    throw HistoryStoreError.sqlite(String(cString: sqlite3_errmsg(database)))
                }
            }
            return results
        }
    }

    public func stats(
        range: InsightRange,
        language: ProofreadingLanguage? = nil,
        now: Date = Date(),
        calendar: Calendar = .current
    ) throws -> InsightStats {
        let corrections = try fetchCorrections(
            range: range,
            language: language,
            now: now,
            calendar: calendar
        )
        let activity = try fetchActivityEvents(
            range: range,
            language: language,
            now: now,
            calendar: calendar
        )
        return InsightsCalculator.stats(
            corrections: corrections,
            activity: activity,
            range: range,
            language: language,
            now: now,
            calendar: calendar
        )
    }

    /// Records only aggregate activity counts and timestamps, never user prose.
    public func recordActivity(
        _ metric: ActivityMetric,
        count: Int = 1,
        language: ProofreadingLanguage = .polish,
        at timestamp: Date = Date()
    ) throws {
        guard count > 0 else { return }
        try withLock {
            let statement = try prepareLocked(
                """
                INSERT INTO activity_events (created_at, metric, count, language)
                VALUES (?, ?, ?, ?);
                """
            )
            defer { sqlite3_finalize(statement) }
            sqlite3_bind_double(statement, 1, timestamp.timeIntervalSince1970)
            bind(metric.rawValue, to: statement, index: 2)
            sqlite3_bind_int64(statement, 3, Int64(count))
            bind(language.rawValue, to: statement, index: 4)
            try checkDone(sqlite3_step(statement), database: database)
            try enforceFilePermissions()
        }
    }

    public func fetchActivityEvents(
        range: InsightRange = .allTime,
        language: ProofreadingLanguage? = nil,
        now: Date = Date(),
        calendar: Calendar = .current
    ) throws -> [ActivityEvent] {
        try withLock {
            var sql = "SELECT created_at, metric, count, language FROM activity_events WHERE 1 = 1"
            var start: Double?
            if let windowStart = range.windowStart(now: now, calendar: calendar) {
                sql += " AND created_at >= ?"
                start = windowStart.timeIntervalSince1970
            }
            if language != nil {
                sql += " AND language = ?"
            }
            sql += " ORDER BY created_at ASC, id ASC;"
            let statement = try prepareLocked(sql)
            defer { sqlite3_finalize(statement) }
            var index: Int32 = 1
            if let start {
                sqlite3_bind_double(statement, index, start)
                index += 1
            }
            if let language {
                bind(language.rawValue, to: statement, index: index)
            }
            var events: [ActivityEvent] = []
            while true {
                let code = sqlite3_step(statement)
                if code == SQLITE_ROW {
                    let timestamp = Date(timeIntervalSince1970: sqlite3_column_double(statement, 0))
                    let metricRaw = columnString(statement, 1)
                    guard let metric = ActivityMetric(rawValue: metricRaw) else {
                        throw HistoryStoreError.corruptData
                    }
                    let count = Int(sqlite3_column_int64(statement, 2))
                    let rowLanguage = ProofreadingLanguage(rawValue: columnString(statement, 3)) ?? .polish
                    events.append(
                        ActivityEvent(
                            timestamp: timestamp,
                            metric: metric,
                            count: max(0, count),
                            language: rowLanguage
                        )
                    )
                } else if code == SQLITE_DONE {
                    break
                } else {
                    throw HistoryStoreError.sqlite(String(cString: sqlite3_errmsg(database)))
                }
            }
            return events
        }
    }

    @discardableResult
    public func saveReport(_ report: WeeklyCoachingReport) throws -> WeeklyCoachingReport {
        try withLock {
            let payload = report.withID(nil)
            let data = try JSONEncoder().encode(payload)
            let json = String(data: data, encoding: .utf8) ?? "{}"
            let statement = try prepareLocked(
                """
                INSERT INTO coaching_reports
                (generated_at, period_start, period_end, trigger, content_json, language)
                VALUES (?, ?, ?, ?, ?, ?);
                """
            )
            defer { sqlite3_finalize(statement) }
            sqlite3_bind_double(statement, 1, report.generatedAt.timeIntervalSince1970)
            sqlite3_bind_double(statement, 2, report.periodStart.timeIntervalSince1970)
            sqlite3_bind_double(statement, 3, report.periodEnd.timeIntervalSince1970)
            bind(report.trigger.rawValue, to: statement, index: 4)
            bind(json, to: statement, index: 5)
            bind(report.language.rawValue, to: statement, index: 6)
            try checkDone(sqlite3_step(statement), database: database)
            let rowID = sqlite3_last_insert_rowid(database)
            try enforceFilePermissions()
            return report.withID(rowID)
        }
    }

    public func fetchReports(
        limit: Int = 20,
        language: ProofreadingLanguage? = nil
    ) throws -> [WeeklyCoachingReport] {
        try withLock {
            var sql = "SELECT id, content_json, language FROM coaching_reports"
            if language != nil {
                sql += " WHERE language = ?"
            }
            sql += " ORDER BY generated_at DESC, id DESC LIMIT ?;"
            let statement = try prepareLocked(sql)
            defer { sqlite3_finalize(statement) }
            var index: Int32 = 1
            if let language {
                bind(language.rawValue, to: statement, index: index)
                index += 1
            }
            sqlite3_bind_int(statement, index, Int32(max(1, limit)))
            var reports: [WeeklyCoachingReport] = []
            while true {
                let code = sqlite3_step(statement)
                if code == SQLITE_ROW {
                    let id = sqlite3_column_int64(statement, 0)
                    let json = columnString(statement, 1)
                    let rowLanguageRaw = columnString(statement, 2)
                    guard let data = json.data(using: .utf8),
                        let decoded = try? JSONDecoder().decode(WeeklyCoachingReport.self, from: data)
                    else {
                        throw HistoryStoreError.corruptData
                    }
                    let columnFilter = LanguageFilter(rawValue: rowLanguageRaw) ?? decoded.language
                    reports.append(decoded.withID(id).withLanguage(columnFilter))
                } else if code == SQLITE_DONE {
                    break
                } else {
                    throw HistoryStoreError.sqlite(String(cString: sqlite3_errmsg(database)))
                }
            }
            return reports
        }
    }

    public func latestReportDate(trigger: CoachingTrigger) throws -> Date? {
        try withLock {
            let statement = try prepareLocked(
                "SELECT MAX(generated_at) FROM coaching_reports WHERE trigger = ?;"
            )
            defer { sqlite3_finalize(statement) }
            bind(trigger.rawValue, to: statement, index: 1)
            let code = sqlite3_step(statement)
            guard code == SQLITE_ROW else {
                throw HistoryStoreError.sqlite(String(cString: sqlite3_errmsg(database)))
            }
            if sqlite3_column_type(statement, 0) == SQLITE_NULL { return nil }
            return Date(timeIntervalSince1970: sqlite3_column_double(statement, 0))
        }
    }

    public func deleteAllHistory() throws {
        try withLock {
            try execLocked("DELETE FROM corrections; DELETE FROM coaching_reports; DELETE FROM activity_events;")
            try execLocked("PRAGMA wal_checkpoint(TRUNCATE);")
            try execLocked("VACUUM;")
            try execLocked("PRAGMA wal_checkpoint(TRUNCATE);")
            try enforceFilePermissions()
        }
    }

    private static func escapeLike(_ text: String) -> String {
        var escaped = ""
        for character in text {
            switch character {
            case "\\": escaped += "\\\\"
            case "%": escaped += "\\%"
            case "_": escaped += "\\_"
            default: escaped.append(character)
            }
        }
        return escaped
    }
}
