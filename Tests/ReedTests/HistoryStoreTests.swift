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
        appBundleID: String? = "com.example.Writer"
    ) throws -> Int64 {
        try store.recordAccepted(
            original: original,
            suggestion: suggestion,
            explanation: explanation,
            category: category,
            edits: TextDiff.edits(original: original, suggestion: suggestion),
            appBundleID: appBundleID,
            at: timestamp
        )
    }

    @Test("Records accepted corrections and reads them newest first")
    func recordAndFetch() throws {
        let store = try makeStore()
        let first = try record(
            store,
            original: "Lubie kawe",
            suggestion: "Lubię kawę",
            category: .spelling,
            at: makeDate(2026, 12, 20, 10),
            explanation: "Diakrytyki."
        )
        let second = try record(
            store,
            original: "Wczoraj poszłem do sklepu.",
            suggestion: "Wczoraj poszedłem do sklepu.",
            category: .inflection,
            at: makeDate(2026, 12, 21, 10)
        )
        #expect(first > 0)
        #expect(second > first)

        let fetched = try store.fetchCorrections(range: .allTime)
        #expect(fetched.count == 2)
        #expect(fetched[0].id == second)
        #expect(fetched[0].original == "Wczoraj poszłem do sklepu.")
        #expect(fetched[0].category == .inflection)
        #expect(fetched[0].edits.count == 1)
        #expect(fetched[0].appBundleID == "com.example.Writer")
        #expect(fetched[1].id == first)
        #expect(fetched[1].explanation == "Diakrytyki.")
        #expect(fetched[1].edits.first?.replacement == "Lubię")
    }

    @Test("Search ignores case and Polish diacritics across fields")
    func searchFolding() throws {
        let store = try makeStore()
        try record(
            store,
            original: "Lubie kawe",
            suggestion: "Lubię kawę",
            category: .spelling,
            at: makeDate(2026, 12, 20, 10),
            explanation: "Poprawione diakrytyki."
        )
        try record(
            store,
            original: "Wczoraj poszłem do sklepu.",
            suggestion: "Wczoraj poszedłem do sklepu.",
            category: .inflection,
            at: makeDate(2026, 12, 21, 10),
            explanation: "Czas przeszły."
        )

        #expect(try store.fetchCorrections(search: "lubie").count == 1)
        #expect(try store.fetchCorrections(search: "KAWĘ").count == 1)
        #expect(try store.fetchCorrections(search: "kawę").first?.original == "Lubie kawe")
        #expect(try store.fetchCorrections(search: "poszlem").count == 1)
        #expect(try store.fetchCorrections(search: "POSZEDŁEM").count == 1)
        #expect(try store.fetchCorrections(search: "diakrytyki").count == 1)
        #expect(try store.fetchCorrections(search: "czas przeszły").count == 1)
        #expect(try store.fetchCorrections(search: "   ").count == 2)
        #expect(try store.fetchCorrections(search: "nie ma takiego").isEmpty)
    }

    @Test("Search treats percent and underscore literally")
    func searchEscapesWildcards() throws {
        let store = try makeStore()
        try record(
            store,
            original: "Rabat 50% dzisiaj",
            suggestion: "Rabat 50% dzisiaj.",
            category: .punctuation,
            at: makeDate(2026, 12, 20, 10)
        )
        try record(
            store,
            original: "Rabat 500 dzisiaj",
            suggestion: "Rabat 500 dzisiaj.",
            category: .punctuation,
            at: makeDate(2026, 12, 21, 10)
        )
        #expect(try store.fetchCorrections(search: "50%").count == 1)
        #expect(try store.fetchCorrections(search: "50_").isEmpty)
        #expect(try store.fetchCorrections(search: "500").count == 1)
    }

    @Test("Time ranges filter corrections relative to now")
    func timeRanges() throws {
        let store = try makeStore()
        let now = makeDate(2026, 12, 23, 12)
        try record(
            store,
            original: "Wczoraj poszłem do sklepu.",
            suggestion: "Wczoraj poszedłem do sklepu.",
            category: .inflection,
            at: makeDate(2026, 12, 21, 10)
        )
        try record(
            store,
            original: "Lubie kawe",
            suggestion: "Lubię kawę",
            category: .spelling,
            at: makeDate(2026, 12, 10, 10)
        )
        let last7 = try store.fetchCorrections(range: .last7Days, now: now, calendar: fixedCalendar())
        #expect(last7.count == 1)
        #expect(last7[0].category == .inflection)
        let last30 = try store.fetchCorrections(range: .last30Days, now: now, calendar: fixedCalendar())
        #expect(last30.count == 2)
        let all = try store.fetchCorrections(range: .allTime, now: now, calendar: fixedCalendar())
        #expect(all.count == 2)
    }

    @Test("Stats aggregate categories, buckets and recurring edits")
    func statsAndRecurring() throws {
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
            at: makeDate(2026, 12, 22, 11)
        )

        let stats = try store.stats(range: .last7Days, now: now, calendar: fixedCalendar())
        #expect(stats.totalAccepted == 4)
        #expect(stats.categoryCounts.first?.category == .inflection)
        #expect(stats.displayCategories.first == .inflection)
        #expect(stats.displayCategories.map { stats.count(for: $0) } == [2, 1, 1, 0, 0, 0])
        #expect(stats.count(for: .inflection) == 2)
        #expect(stats.count(for: .loanword) == 1)
        #expect(stats.count(for: .spelling) == 1)
        #expect(stats.recurringEdits.count == 1)
        #expect(stats.recurringEdits[0].original == "Wczoraj poszłem do sklepu.")
        #expect(stats.recurringEdits[0].count == 2)
        #expect(stats.recurringEdits[0].category == .inflection)
        #expect(stats.buckets.count == 7)
        #expect(stats.buckets.map(\.count).reduce(0, +) == 4)
        #expect(stats.buckets[3].count == 1)  // Dec 20
        #expect(stats.buckets[4].count == 1)  // Dec 21
        #expect(stats.buckets[5].count == 2)  // Dec 22
    }

    @Test("Activity metrics aggregate counts per range and align checked buckets")
    func activityMetrics() throws {
        let store = try makeStore()
        let now = makeDate(2026, 12, 23, 12)
        try store.recordActivity(.sentencesChecked, count: 1, at: makeDate(2026, 12, 17, 9))
        try store.recordActivity(.sentencesChecked, count: 3, at: makeDate(2026, 12, 22, 9))
        try store.recordActivity(.wordsChecked, count: 18, at: makeDate(2026, 12, 17, 9))
        try store.recordActivity(.wordsChecked, count: 24, at: makeDate(2026, 12, 22, 9))
        try store.recordActivity(.suggestionsDismissed, count: 2, at: makeDate(2026, 12, 22, 10))
        try store.recordActivity(.sentencesChecked, count: 5, at: makeDate(2026, 12, 16, 23))
        try store.recordActivity(.sentencesChecked, count: 2, at: makeDate(2026, 12, 12, 10))
        try store.recordActivity(.sentencesChecked, count: 0, at: makeDate(2026, 12, 22, 11))

        let last7 = try store.stats(range: .last7Days, now: now, calendar: fixedCalendar())
        #expect(last7.sentencesChecked == 4)
        #expect(last7.wordsChecked == 42)
        #expect(last7.suggestionsDismissed == 2)
        #expect(last7.checkedBuckets.count == 7)
        #expect(last7.checkedBuckets.map(\.count).reduce(0, +) == 4)
        #expect(last7.checkedBuckets.first?.start == makeDate(2026, 12, 17, 0))
        #expect(last7.checkedBuckets.first?.count == 1)
        #expect(last7.checkedBuckets.last?.start == makeDate(2026, 12, 23, 0))
        #expect(last7.checkedBuckets.last?.count == 0)
        #expect(last7.checkedBuckets[5].start == makeDate(2026, 12, 22, 0))
        #expect(last7.checkedBuckets[5].count == 3)

        let all = try store.stats(range: .allTime, now: now, calendar: fixedCalendar())
        #expect(all.sentencesChecked == 11)
        #expect(all.wordsChecked == 42)
        #expect(all.suggestionsDismissed == 2)
        #expect(all.checkedBuckets.count == 12)
        #expect(all.buckets.count == 12)
        #expect(all.checkedBuckets.map(\.count).reduce(0, +) == 11)
        #expect(all.checkedBuckets.last?.count == 11)

        let events = try store.fetchActivityEvents(range: .last7Days, now: now, calendar: fixedCalendar())
        #expect(events.count == 5)
        #expect(events.allSatisfy { $0.metric != .sentencesChecked || $0.count > 0 })
    }

    @Test("Last 7 and 30 days use inclusive calendar-day windows for filters and buckets")
    func inclusiveCalendarWindows() throws {
        let store = try makeStore()
        let now = makeDate(2026, 12, 23, 12)
        try record(
            store,
            original: "Stare zdanie",
            suggestion: "Stare zdanie.",
            category: .punctuation,
            at: makeDate(2026, 12, 16, 23, 59)
        )
        try record(
            store,
            original: "Pierwszy dzien",
            suggestion: "Pierwszy dzień.",
            category: .spelling,
            at: makeDate(2026, 12, 17, 0, 0)
        )
        try record(
            store,
            original: "Dzis",
            suggestion: "Dziś.",
            category: .spelling,
            at: makeDate(2026, 12, 23, 11, 59)
        )

        let last7 = try store.fetchCorrections(
            range: .last7Days,
            now: now,
            calendar: fixedCalendar()
        )
        #expect(last7.count == 2)
        #expect(!last7.contains { $0.original == "Stare zdanie" })
        #expect(last7.allSatisfy { $0.timestamp >= makeDate(2026, 12, 17, 0, 0) })

        let stats = try store.stats(range: .last7Days, now: now, calendar: fixedCalendar())
        #expect(stats.buckets.count == 7)
        #expect(stats.buckets.first?.start == makeDate(2026, 12, 17, 0, 0))
        #expect(stats.buckets.last?.start == makeDate(2026, 12, 23, 0, 0))
        #expect(stats.buckets.map(\.count).reduce(0, +) == 2)
        #expect(stats.buckets.first?.count == 1)
        #expect(stats.buckets.last?.count == 1)

        try record(
            store,
            original: "Za stary",
            suggestion: "Za stary.",
            category: .punctuation,
            at: makeDate(2026, 11, 23, 23, 59)
        )
        try record(
            store,
            original: "Przed miesiacem",
            suggestion: "Przed miesiącem.",
            category: .spelling,
            at: makeDate(2026, 11, 24, 0, 0)
        )
        let last30 = try store.stats(range: .last30Days, now: now, calendar: fixedCalendar())
        #expect(last30.buckets.count == 30)
        #expect(last30.buckets.first?.start == makeDate(2026, 11, 24, 0, 0))
        #expect(last30.buckets.last?.start == makeDate(2026, 12, 23, 0, 0))
        #expect(last30.totalAccepted == 4)
        #expect(last30.buckets.first?.count == 1)
        #expect(
            try store.fetchCorrections(range: .last30Days, now: now, calendar: fixedCalendar()).count == 4
        )
    }

    @Test("Reports persist with ids and trigger ordering")
    func reportsPersistence() throws {
        let store = try makeStore()
        let now = makeDate(2026, 12, 20, 19, 5)
        let report = CoachingReportGenerator.generate(
            corrections: [],
            generatedAt: now,
            trigger: .scheduled,
            calendar: fixedCalendar()
        )
        let saved = try store.saveReport(report)
        #expect(saved.id != nil)
        #expect(try store.latestReportDate(trigger: .scheduled) == now)
        #expect(try store.latestReportDate(trigger: .onDemand) == nil)

        let later = makeDate(2026, 12, 21, 10)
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
        #expect(reports[1].id == saved.id)
        #expect(reports[1].summary.contains("No accepted corrections in the last 7 days"))
        #expect(try store.latestReportDate(trigger: .scheduled) == now)

        try store.deleteAllHistory()
        #expect(try store.fetchCorrections().isEmpty)
        #expect(try store.fetchReports().isEmpty)
        #expect(try store.latestReportDate(trigger: .scheduled) == nil)
    }

    @Test("Stored legacy Polish reports return English copy and preserve examples")
    func legacyReportFetchLocalizesCopy() throws {
        let store = try makeStore()
        let original = "Wczoraj poszłem do sklepu."
        let suggestion = "Wczoraj poszedłem do sklepu."
        let lastSeen = makeDate(2026, 12, 20, 10)
        let legacy = WeeklyCoachingReport(
            generatedAt: makeDate(2026, 12, 20, 19, 5),
            periodStart: makeDate(2026, 12, 14, 0, 0),
            periodEnd: makeDate(2026, 12, 20, 19, 5),
            trigger: .scheduled,
            totalAccepted: 2,
            categoryCounts: [CategoryCount(category: .inflection, count: 2)],
            recurringEdits: [
                RecurringEdit(
                    original: original,
                    suggestion: suggestion,
                    category: .inflection,
                    count: 2,
                    lastSeen: lastSeen
                )
            ],
            summary:
                "W ciągu ostatnich 7 dni przyjęto 2 poprawki w języku polskim. Najczęstsza kategoria to Fleksja (2 poprawki). Ten sam wzorzec powtórzył się 2 razy: „Wczoraj poszłem do sklepu.” → „Wczoraj poszedłem do sklepu.”.",
            tips: [
                CoachingTip(
                    category: .inflection,
                    text:
                        "Dopasuj przypadek, rodzaj i liczbę końcówek; przeczytaj ponownie pary rzeczownik–przymiotnik. Ten wzorzec powtórzył się w tym tygodniu 2 razy — zwolnij, gdy go zauważysz."
                )
            ],
            categoryExamples: [
                CategoryExamples(
                    category: .inflection,
                    examples: [CoachingExample(original: original, suggestion: suggestion)]
                )
            ]
        )
        let saved = try store.saveReport(legacy)
        let reports = try store.fetchReports()
        #expect(reports.count == 1)
        #expect(reports.first?.id == saved.id)
        #expect(reports.first?.summary.contains("You accepted 2 Polish corrections in the last 7 days.") == true)
        #expect(reports.first?.tips.first?.text.contains("Match case, gender, and number endings") == true)
        #expect(reports.first?.examples(for: .inflection).first?.original == original)
        #expect(reports.first?.examples(for: .inflection).first?.suggestion == suggestion)
    }

    @Test("History survives closing and reopening the SQLite file")
    func filePersistence() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("reed-history-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("history.sqlite")

        do {
            let store = try HistoryStore(url: url)
            try record(
                store,
                original: "Lubie kawe",
                suggestion: "Lubię kawę",
                category: .spelling,
                at: makeDate(2026, 12, 20, 10)
            )
        }
        let reopened = try HistoryStore(url: url)
        let fetched = try reopened.fetchCorrections(search: "kawę")
        #expect(fetched.count == 1)
        #expect(fetched[0].suggestion == "Lubię kawę")
    }

    @Test("History creates a private directory and enforces file permissions")
    func filePermissions() throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("reed-history-perms-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let directory = base.appendingPathComponent("state", isDirectory: true)
        let url = directory.appendingPathComponent("history.sqlite")

        let store = try HistoryStore(url: url)
        try record(
            store,
            original: "Lubie kawe",
            suggestion: "Lubię kawę",
            category: .spelling,
            at: makeDate(2026, 12, 20, 10)
        )
        try store.recordActivity(.sentencesChecked, count: 1, at: makeDate(2026, 12, 20, 10))
        try store.recordActivity(.wordsChecked, count: 2, at: makeDate(2026, 12, 20, 10))

        let directoryPermissions = try FileManager.default.attributesOfItem(atPath: directory.path)[.posixPermissions]
        #expect((directoryPermissions as? NSNumber)?.intValue == 0o700)

        for path in [url.path, url.path + "-wal", url.path + "-shm"] {
            #expect(FileManager.default.fileExists(atPath: path))
            let attributes = try FileManager.default.attributesOfItem(atPath: path)
            #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        }
    }

    @Test("Delete-all removes rows and leaves no deleted text in SQLite files")
    func deleteAllScrubsFiles() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("reed-history-scrub-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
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
            let report = CoachingReportGenerator.generate(
                corrections: [],
                generatedAt: makeDate(2026, 12, 20, 19, 5),
                trigger: .scheduled,
                calendar: fixedCalendar()
            )
            _ = try store.saveReport(report)
            try store.recordActivity(.sentencesChecked, count: 4, at: makeDate(2026, 12, 20, 10))
            try store.recordActivity(.wordsChecked, count: 20, at: makeDate(2026, 12, 20, 10))
            try store.recordActivity(.suggestionsDismissed, count: 1, at: makeDate(2026, 12, 20, 10))

            try store.deleteAllHistory()
            #expect(try store.fetchCorrections().isEmpty)
            #expect(try store.fetchReports().isEmpty)
            #expect(try store.fetchActivityEvents().isEmpty)
            let cleared = try store.stats(range: .allTime, now: makeDate(2026, 12, 20, 12), calendar: fixedCalendar())
            #expect(cleared.totalAccepted == 0)
            #expect(cleared.sentencesChecked == 0)
            #expect(cleared.wordsChecked == 0)
            #expect(cleared.suggestionsDismissed == 0)

            let files = [url.path, url.path + "-wal", url.path + "-shm"]
            for path in files where FileManager.default.fileExists(atPath: path) {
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
            for path in files where FileManager.default.fileExists(atPath: path) {
                let attributes = try FileManager.default.attributesOfItem(atPath: path)
                #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
            }
        }

        let reopened = try HistoryStore(url: url)
        #expect(try reopened.fetchCorrections().isEmpty)
        #expect(try reopened.fetchReports().isEmpty)
    }

    @Test("SQLite v2 database migrates to v3 preserving legacy rows as Polish and filtering by language")
    func v2ToV3MigrationAndLanguageFiltering() throws {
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
        let schemaCode = sqlite3_exec(db, legacySchema, nil, nil, nil)
        #expect(schemaCode == SQLITE_OK)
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
        let correctionCode = sqlite3_exec(db, insertCorrection, nil, nil, nil)
        let activityCode = sqlite3_exec(db, insertActivity, nil, nil, nil)
        let reportCode = sqlite3_exec(db, insertReport, nil, nil, nil)
        #expect(correctionCode == SQLITE_OK)
        #expect(activityCode == SQLITE_OK)
        #expect(reportCode == SQLITE_OK)
        sqlite3_close(db)

        let store = try HistoryStore(url: url)
        let migratedCorrections = try store.fetchCorrections()
        #expect(migratedCorrections.count == 1)
        #expect(migratedCorrections[0].language == .polish)

        let migratedActivity = try store.fetchActivityEvents()
        #expect(migratedActivity.count == 1)
        #expect(migratedActivity[0].language == .polish)

        let migratedReports = try store.fetchReports()
        #expect(migratedReports.count == 1)
        #expect(migratedReports[0].language == .polish)

        try store.recordAccepted(
            original: "She depend from me.",
            suggestion: "She depends on me.",
            explanation: "Fixed agreement and preposition.",
            category: .inflection,
            edits: TextDiff.edits(original: "She depend from me.", suggestion: "She depends on me."),
            appBundleID: "com.apple.TextEdit",
            language: .english,
            at: now
        )
        try store.recordActivity(.sentencesChecked, count: 2, language: .english, at: now)

        #expect(try store.fetchCorrections(language: nil).count == 2)
        #expect(try store.fetchCorrections(language: .polish).count == 1)
        #expect(try store.fetchCorrections(language: .english).count == 1)
        let allStats = try store.stats(
            range: .allTime,
            language: nil,
            now: now,
            calendar: fixedCalendar()
        )
        let polishStats = try store.stats(
            range: .allTime,
            language: .polish,
            now: now,
            calendar: fixedCalendar()
        )
        let englishStats = try store.stats(
            range: .allTime,
            language: .english,
            now: now,
            calendar: fixedCalendar()
        )
        #expect(allStats.sentencesChecked == 5)
        #expect(polishStats.sentencesChecked == 3)
        #expect(englishStats.sentencesChecked == 2)

        var versionDB: OpaquePointer?
        let versionOpenCode = sqlite3_open(url.path, &versionDB)
        #expect(versionOpenCode == SQLITE_OK)
        defer { if let versionDB { sqlite3_close(versionDB) } }
        var stmt: OpaquePointer?
        let prepareCode = sqlite3_prepare_v2(versionDB, "PRAGMA user_version;", -1, &stmt, nil)
        #expect(prepareCode == SQLITE_OK)
        defer { if let stmt { sqlite3_finalize(stmt) } }
        let stepCode = sqlite3_step(stmt)
        #expect(stepCode == SQLITE_ROW)
        #expect(sqlite3_column_int(stmt, 0) == 3)
    }
}
