import Foundation
import SQLite3
import Testing

@testable import ReedCore

@Suite("SQLite correction history")
struct HistoryStoreTests {
    private func makeStore() throws -> HistoryStore {
        try HistoryStore(path: ":memory:")
    }

    @discardableResult
    private func record(
        _ store: HistoryStore,
        original: String,
        suggestion: String,
        category: MistakeCategory,
        at timestamp: Date,
        explanation: String = "Wyjaśnienie.",
        appBundleID: String? = "com.example.Writer",
        language: ProofreadingLanguage = .polish
    ) throws -> Int64 {
        try store.recordAccepted(
            original: original,
            suggestion: suggestion,
            explanation: explanation,
            category: category,
            edits: TextDiff.edits(original: original, suggestion: suggestion),
            appBundleID: appBundleID,
            language: language,
            at: timestamp
        )
    }

    @Test("Records, search, stats, activity and reports work together across languages")
    func recordsSearchStatsAndReports() throws {
        let store = try makeStore()
        let now = makeDate(2026, 12, 23, 12)
        for day in [20, 21] {
            try record(
                store,
                original: "Wczoraj poszłem do sklepu.",
                suggestion: "Wczoraj poszedłem do sklepu.",
                category: .inflection,
                at: makeDate(2026, 12, day, 9)
            )
        }
        try record(
            store,
            original: "Zrób review tego",
            suggestion: "Zrób przegląd tego",
            category: .loanword,
            at: makeDate(2026, 12, 22, 9)
        )
        try record(
            store,
            original: "Lubie kawe",
            suggestion: "Lubię kawę",
            category: .spelling,
            at: makeDate(2026, 12, 22, 11),
            explanation: "Poprawione diakrytyki."
        )
        try record(
            store,
            original: "She depend from me.",
            suggestion: "She depends on me.",
            category: .inflection,
            at: makeDate(2026, 12, 22, 12),
            explanation: "Fixed agreement and preposition.",
            language: .english
        )
        try record(
            store,
            original: "Stare zdanie",
            suggestion: "Stare zdanie.",
            category: .punctuation,
            at: makeDate(2026, 12, 16, 23, 59)
        )

        let all = try store.fetchCorrections()
        #expect(all.count == 6)
        #expect(all.first?.original == "She depend from me.")
        #expect(all.first?.language == .english)
        #expect(all.first?.edits.count == 2)
        #expect(all.first?.appBundleID == "com.example.Writer")

        #expect(try store.fetchCorrections(search: "lubie").count == 1)
        #expect(try store.fetchCorrections(search: "KAWĘ").count == 1)
        #expect(try store.fetchCorrections(search: "poszlem").count == 2)
        #expect(try store.fetchCorrections(search: "   ").count == 6)
        #expect(try store.fetchCorrections(search: "nie ma takiego").isEmpty)
        #expect(try store.fetchCorrections(range: .last7Days, now: now, calendar: fixedCalendar()).count == 5)
        #expect(try store.fetchCorrections(language: .polish).count == 5)
        #expect(try store.fetchCorrections(language: .english).count == 1)

        try store.recordActivity(.sentencesChecked, count: 1, at: makeDate(2026, 12, 17, 9))
        try store.recordActivity(.sentencesChecked, count: 3, language: .english, at: makeDate(2026, 12, 22, 9))
        try store.recordActivity(.wordsChecked, count: 18, at: makeDate(2026, 12, 17, 9))
        try store.recordActivity(.wordsChecked, count: 24, at: makeDate(2026, 12, 22, 9))
        try store.recordActivity(.suggestionsDismissed, count: 2, at: makeDate(2026, 12, 22, 10))
        try store.recordActivity(.sentencesChecked, count: 5, at: makeDate(2026, 12, 16, 23))

        let stats = try store.stats(range: .last7Days, now: now, calendar: fixedCalendar())
        #expect(stats.totalAccepted == 5)
        #expect(stats.count(for: .inflection) == 3)
        #expect(stats.count(for: .loanword) == 1)
        #expect(stats.count(for: .spelling) == 1)
        #expect(stats.recurringEdits.count == 1)
        #expect(stats.recurringEdits.first?.original == "Wczoraj poszłem do sklepu.")
        #expect(stats.recurringEdits.first?.count == 2)
        #expect(stats.buckets.count == 7)
        #expect(stats.buckets.map(\.count).reduce(0, +) == 5)
        #expect(stats.sentencesChecked == 4)
        #expect(stats.wordsChecked == 42)
        #expect(stats.suggestionsDismissed == 2)
        #expect(stats.checkedBuckets.count == 7)
        #expect(stats.checkedBuckets.map(\.count).reduce(0, +) == 4)

        let polishStats = try store.stats(range: .last7Days, language: .polish, now: now, calendar: fixedCalendar())
        let englishStats = try store.stats(range: .last7Days, language: .english, now: now, calendar: fixedCalendar())
        #expect(polishStats.sentencesChecked == 1)
        #expect(englishStats.sentencesChecked == 3)

        let scheduled = try store.saveReport(
            CoachingReportGenerator.generate(
                corrections: [],
                generatedAt: now,
                trigger: .scheduled,
                calendar: fixedCalendar()
            )
        )
        let later = makeDate(2026, 12, 24, 10)
        let onDemand = try store.saveReport(
            CoachingReportGenerator.generate(
                corrections: [],
                generatedAt: later,
                trigger: .onDemand,
                calendar: fixedCalendar()
            )
        )
        let reports = try store.fetchReports()
        #expect(reports.count == 2)
        #expect(reports[0].id == onDemand.id)
        #expect(reports[0].trigger == .onDemand)
        #expect(reports[1].id == scheduled.id)
        #expect(try store.latestReportDate(trigger: .scheduled) == now)
        #expect(try store.latestReportDate(trigger: .onDemand) == later)
    }

    @Test("File persistence keeps private permissions and delete-all scrubs SQLite files")
    func filePersistencePermissionsAndDeleteAllScrubData() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("reed-history-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("history.sqlite")
        let marker = "PRIVATE-MARKER-7f9c2a"
        let marker2 = "PRIVATE-SUGGESTION-4b8e1d"

        do {
            let store = try HistoryStore(url: url)
            try record(
                store,
                original: "Tekst \(marker).",
                suggestion: "Tekst \(marker2).",
                category: .spelling,
                at: makeDate(2026, 12, 20, 10)
            )
            _ = try store.saveReport(
                CoachingReportGenerator.generate(
                    corrections: [],
                    generatedAt: makeDate(2026, 12, 20, 19, 5),
                    trigger: .scheduled,
                    calendar: fixedCalendar()
                )
            )
            try store.recordActivity(.sentencesChecked, count: 4, at: makeDate(2026, 12, 20, 10))

            let directoryPermissions = try FileManager.default.attributesOfItem(atPath: directory.path)[
                .posixPermissions
            ]
            #expect((directoryPermissions as? NSNumber)?.intValue == 0o700)
            for path in [url.path, url.path + "-wal", url.path + "-shm"]
            where FileManager.default.fileExists(atPath: path) {
                let attributes = try FileManager.default.attributesOfItem(atPath: path)
                #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
            }

            try store.deleteAllHistory()
            #expect(try store.fetchCorrections().isEmpty)
            #expect(try store.fetchReports().isEmpty)
            #expect(try store.fetchActivityEvents().isEmpty)
            #expect(
                try store.stats(range: .allTime, now: makeDate(2026, 12, 20, 12), calendar: fixedCalendar())
                    .totalAccepted == 0)

            for path in [url.path, url.path + "-wal", url.path + "-shm"]
            where FileManager.default.fileExists(atPath: path) {
                let data = try Data(contentsOf: URL(fileURLWithPath: path))
                let text = String(decoding: data, as: UTF8.self)
                #expect(!text.contains(marker))
                #expect(!text.contains(marker2))
            }
            let walPath = url.path + "-wal"
            if FileManager.default.fileExists(atPath: walPath) {
                let walSize = try FileManager.default.attributesOfItem(atPath: walPath)[.size] as? NSNumber
                #expect(walSize?.intValue == 0)
            }
        }

        let reopened = try HistoryStore(url: url)
        #expect(try reopened.fetchCorrections().isEmpty)
        #expect(try reopened.fetchReports().isEmpty)
        try record(
            reopened,
            original: "Lubie kawe",
            suggestion: "Lubię kawę",
            category: .spelling,
            at: makeDate(2026, 12, 20, 10)
        )
        let fetched = try HistoryStore(url: url).fetchCorrections(search: "kawę")
        #expect(fetched.count == 1)
        #expect(fetched.first?.suggestion == "Lubię kawę")
    }

    @Test("SQLite v2 migrates to v3 preserving Polish rows and filtering by language")
    func migratesLegacyV2DatabaseAndFiltersByLanguage() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("reed-history-v2-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("history.sqlite")

        var database: OpaquePointer?
        let openCode = sqlite3_open(url.path, &database)
        #expect(openCode == SQLITE_OK)
        guard let db = database else {
            Issue.record("Failed to open raw v2 SQLite database")
            return
        }
        let legacySchema = """
            CREATE TABLE corrections (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                created_at REAL NOT NULL,
                original TEXT NOT NULL,
                suggestion TEXT NOT NULL,
                explanation TEXT NOT NULL,
                category TEXT NOT NULL,
                edits_json TEXT NOT NULL,
                app_bundle_id TEXT,
                search_text TEXT NOT NULL
            );
            CREATE TABLE coaching_reports (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                generated_at REAL NOT NULL,
                period_start REAL NOT NULL,
                period_end REAL NOT NULL,
                trigger TEXT NOT NULL,
                content_json TEXT NOT NULL
            );
            CREATE TABLE activity_events (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                created_at REAL NOT NULL,
                metric TEXT NOT NULL,
                count INTEGER NOT NULL
            );
            PRAGMA user_version = 2;
            """
        #expect(sqlite3_exec(db, legacySchema, nil, nil, nil) == SQLITE_OK)
        let now = makeDate(2026, 12, 23, 12)
        let timestamp = now.timeIntervalSince1970
        let insertCorrection = """
            INSERT INTO corrections
            (created_at, original, suggestion, explanation, category, edits_json, app_bundle_id, search_text)
            VALUES (\(timestamp), 'Lubie kawe', 'Lubię kawę', 'Diacritics.', 'spelling', '[]', 'com.apple.TextEdit', 'lubie kawe');
            """
        let insertActivity = """
            INSERT INTO activity_events (created_at, metric, count)
            VALUES (\(timestamp), 'sentencesChecked', 3);
            """
        let reportJSON = """
            {"generatedAt":0,"periodStart":0,"periodEnd":0,"trigger":"onDemand","totalAccepted":1,"categoryCounts":[{"category":"spelling","count":1}],"recurringEdits":[],"summary":"Legacy report.","tips":[]}
            """
        let insertReport = """
            INSERT INTO coaching_reports (generated_at, period_start, period_end, trigger, content_json)
            VALUES (\(timestamp), 0, \(timestamp), 'onDemand', '\(reportJSON)');
            """
        #expect(sqlite3_exec(db, insertCorrection, nil, nil, nil) == SQLITE_OK)
        #expect(sqlite3_exec(db, insertActivity, nil, nil, nil) == SQLITE_OK)
        #expect(sqlite3_exec(db, insertReport, nil, nil, nil) == SQLITE_OK)
        sqlite3_close(db)

        let store = try HistoryStore(url: url)
        let corrections = try store.fetchCorrections()
        #expect(corrections.count == 1)
        #expect(corrections[0].language == .polish)
        let activity = try store.fetchActivityEvents()
        #expect(activity.count == 1)
        #expect(activity[0].language == .polish)
        let reports = try store.fetchReports()
        #expect(reports.count == 1)
        #expect(reports[0].language == .polish)

        try record(
            store,
            original: "She depend from me.",
            suggestion: "She depends on me.",
            category: .inflection,
            at: now,
            explanation: "Fixed agreement and preposition.",
            language: .english
        )
        try store.recordActivity(.sentencesChecked, count: 2, language: .english, at: now)
        #expect(try store.fetchCorrections(language: nil).count == 2)
        #expect(try store.fetchCorrections(language: .polish).count == 1)
        #expect(try store.fetchCorrections(language: .english).count == 1)
        let polishStats = try store.stats(range: .allTime, language: .polish, now: now, calendar: fixedCalendar())
        let englishStats = try store.stats(range: .allTime, language: .english, now: now, calendar: fixedCalendar())
        #expect(polishStats.sentencesChecked == 3)
        #expect(englishStats.sentencesChecked == 2)

        var versionDB: OpaquePointer?
        #expect(sqlite3_open(url.path, &versionDB) == SQLITE_OK)
        defer { if let versionDB { sqlite3_close(versionDB) } }
        var statement: OpaquePointer?
        #expect(sqlite3_prepare_v2(versionDB, "PRAGMA user_version;", -1, &statement, nil) == SQLITE_OK)
        defer { if let statement { sqlite3_finalize(statement) } }
        #expect(sqlite3_step(statement) == SQLITE_ROW)
        #expect(sqlite3_column_int(statement, 0) == 3)
    }
}
