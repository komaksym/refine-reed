import Foundation
import SQLite3
import Testing

@testable import ReedCore

@Suite("Coaching reports and Sunday schedule")
struct CoachingTests {
    private let calendar = fixedCalendar()

    @Test("Equal category counts do not name a single winner")
    func tiedCategories() {
        let counts = [
            CategoryCount(category: .spelling, count: 3),
            CategoryCount(category: .inflection, count: 3),
        ]
        let summary = CoachingReportCopy.summary(
            totalAccepted: 6,
            categoryCounts: counts,
            recurringEdits: [],
            language: .polish
        )
        #expect(summary == "You accepted 6 Polish corrections in the last 7 days.")
        let allSummary = CoachingReportCopy.summary(
            totalAccepted: 6,
            categoryCounts: counts,
            recurringEdits: [],
            language: .all
        )
        #expect(allSummary == "You accepted 6 corrections in the last 7 days.")
        let englishSummary = CoachingReportCopy.summary(
            totalAccepted: 2,
            categoryCounts: counts,
            recurringEdits: [],
            language: .english
        )
        #expect(englishSummary == "You accepted 2 English corrections in the last 7 days.")
    }

    private func correction(
        _ original: String,
        _ suggestion: String,
        category: MistakeCategory,
        at timestamp: Date
    ) -> AcceptedCorrection {
        AcceptedCorrection(
            id: 1,
            timestamp: timestamp,
            original: original,
            suggestion: suggestion,
            explanation: "x",
            category: category,
            edits: TextDiff.edits(original: original, suggestion: suggestion)
        )
    }

    private func seedCorruptCorrectionRow(at url: URL, timestamp: Date) throws {
        var database: OpaquePointer?
        let code = sqlite3_open_v2(url.path, &database, SQLITE_OPEN_READWRITE, nil)
        guard code == SQLITE_OK, let database else {
            let message = database.map { String(cString: sqlite3_errmsg($0)) } ?? "Unknown SQLite error"
            if let database { sqlite3_close(database) }
            throw HistoryStoreError.open(message)
        }
        defer { sqlite3_close(database) }

        let sql = """
            INSERT INTO corrections
            (created_at, original, suggestion, explanation, category, edits_json, app_bundle_id, search_text)
            VALUES (?, 'Stare zdanie', 'Stare zdanie.', 'x', 'punctuation', 'not-json', NULL, 'stare zdanie');
            """
        var statement: OpaquePointer?
        let prepareCode = sqlite3_prepare_v2(database, sql, -1, &statement, nil)
        guard prepareCode == SQLITE_OK, let statement else {
            throw HistoryStoreError.sqlite(String(cString: sqlite3_errmsg(database)))
        }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_double(statement, 1, timestamp.timeIntervalSince1970)
        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw HistoryStoreError.sqlite(String(cString: sqlite3_errmsg(database)))
        }
    }

    @Test("Weekly report summarizes last 7 days, recurring categories and tips")
    func weeklyReport() {
        let now = makeDate(2026, 12, 23, 12)
        let corrections = [
            correction(
                "Wczoraj poszłem do sklepu.", "Wczoraj poszedłem do sklepu.", category: .inflection,
                at: makeDate(2026, 12, 21, 10)),
            correction(
                "Wczoraj poszłem do sklepu.", "Wczoraj poszedłem do sklepu.", category: .inflection,
                at: makeDate(2026, 12, 22, 10)),
            correction("Zrób review tego", "Zrób przegląd tego", category: .loanword, at: makeDate(2026, 12, 22, 12)),
            correction("Stare zdanie", "Stare zdanie.", category: .punctuation, at: makeDate(2026, 12, 10, 10)),
        ]

        let report = CoachingReportGenerator.generate(
            corrections: corrections,
            generatedAt: now,
            trigger: .onDemand,
            language: .polish,
            calendar: calendar
        )
        #expect(report.trigger == .onDemand)
        #expect(report.totalAccepted == 3)
        #expect(report.periodEnd == now)
        #expect(report.periodStart == makeDate(2026, 12, 17, 0, 0))
        #expect(report.categoryCounts.first?.category == .inflection)
        #expect(report.count(for: .inflection) == 2)
        #expect(report.count(for: .loanword) == 1)
        #expect(report.count(for: .punctuation) == 0)
        #expect(report.recurringEdits.count == 1)
        #expect(report.recurringEdits.first?.count == 2)
        #expect(report.summary.contains("You accepted 3 Polish corrections in the last 7 days."))
        #expect(!report.summary.contains("przyjęto"))
        #expect(report.summary.contains("The most frequent category was Inflection (2)."))
        #expect(report.summary.contains("The same edit recurred 2 times"))
        #expect(report.summary.contains("\"Wczoraj poszłem do sklepu.\" → \"Wczoraj poszedłem do sklepu.\""))
        #expect(report.tips.count == 2)
        #expect(report.tips[0].category == .inflection)
        #expect(report.tips[0].text.contains("Match case, gender, and number endings"))
        #expect(!report.tips[0].text.contains("Dopasuj"))
        #expect(report.tips[0].text.contains("This pattern recurred 2 times this week"))
        #expect(report.tips[1].category == .loanword)
        #expect(report.tips[1].text.contains("Legacy category"))
        #expect(!report.tips[1].text.contains("This pattern recurred"))
        #expect(report.categoryExamples.count == 2)
        let inflectionExamples = report.examples(for: .inflection)
        #expect(inflectionExamples.count == 1)
        #expect(inflectionExamples.first?.original == "Wczoraj poszłem do sklepu.")
        #expect(inflectionExamples.first?.suggestion == "Wczoraj poszedłem do sklepu.")
        #expect(report.examples(for: .punctuation).isEmpty)
    }

    @Test("Weekly report window is seven inclusive calendar days")
    func weeklyWindowBoundary() {
        let now = makeDate(2026, 12, 23, 12)
        let corrections = [
            correction(
                "Stare zdanie", "Stare zdanie.", category: .punctuation,
                at: makeDate(2026, 12, 16, 23, 59)),
            correction(
                "Pierwszy dzien", "Pierwszy dzień.", category: .spelling,
                at: makeDate(2026, 12, 17, 0, 0)),
            correction(
                "Ostatnie zdanie", "Ostatnie zdanie.", category: .style,
                at: makeDate(2026, 12, 23, 11, 59)),
        ]
        let report = CoachingReportGenerator.generate(
            corrections: corrections,
            generatedAt: now,
            trigger: .onDemand,
            calendar: calendar
        )
        #expect(report.periodStart == makeDate(2026, 12, 17, 0, 0))
        #expect(report.periodEnd == now)
        #expect(report.totalAccepted == 2)
        #expect(report.count(for: .punctuation) == 0)
        #expect(report.count(for: .spelling) == 1)
        #expect(report.count(for: .style) == 1)
    }

    @Test("Empty week produces a direction-filled report")
    func emptyReport() {
        let now = makeDate(2026, 12, 23, 12)
        let report = CoachingReportGenerator.generate(
            corrections: [],
            generatedAt: now,
            trigger: .scheduled,
            calendar: calendar
        )
        #expect(report.totalAccepted == 0)
        #expect(report.categoryCounts.isEmpty)
        #expect(report.recurringEdits.isEmpty)
        #expect(report.categoryExamples.isEmpty)
        #expect(report.summary.contains("No accepted corrections in the last 7 days"))
        #expect(!report.summary.contains("Brak przyjętych"))
        #expect(report.tips.count == 1)
        #expect(report.tips[0].text.contains("Reread each sentence once before sending"))
        #expect(!report.tips[0].text.contains("Przeczytaj"))
    }

    @Test("Weekly report includes up to three deduplicated examples per category")
    func weeklyExamples() {
        let now = makeDate(2026, 12, 23, 12)
        let corrections = [
            correction("Lubie kawe", "Lubię kawę", category: .spelling, at: makeDate(2026, 12, 17, 10)),
            correction("Lubie kawe", "Lubię kawę", category: .spelling, at: makeDate(2026, 12, 18, 10)),
            correction("Dziekuje", "Dziękuję", category: .spelling, at: makeDate(2026, 12, 19, 10)),
            correction("Juz wiem", "Już wiem", category: .spelling, at: makeDate(2026, 12, 20, 10)),
            correction("Prosze bardzo", "Proszę bardzo", category: .spelling, at: makeDate(2026, 12, 21, 10)),
            correction("Lubie kawe", "Lubię kawę", category: .spelling, at: makeDate(2026, 12, 22, 10)),
            correction("Dobrze , jest", "Dobrze, jest", category: .punctuation, at: makeDate(2026, 12, 22, 12)),
            correction("Stare zdanie", "Stare zdanie.", category: .punctuation, at: makeDate(2026, 12, 10, 10)),
        ]

        let report = CoachingReportGenerator.generate(
            corrections: corrections,
            generatedAt: now,
            trigger: .onDemand,
            calendar: calendar
        )
        #expect(report.categoryExamples.count == 2)
        let spelling = report.categoryExamples.first { $0.category == .spelling }
        #expect(spelling?.examples.count == 3)
        #expect(spelling?.examples.first?.original == "Lubie kawe")
        #expect(spelling?.examples.first?.suggestion == "Lubię kawę")
        let pairs = spelling?.examples.map { "\($0.original)\u{1F}\($0.suggestion)" } ?? []
        #expect(Set(pairs).count == pairs.count)

        let punctuation = report.examples(for: .punctuation)
        #expect(punctuation.count == 1)
        #expect(punctuation.first?.original == "Dobrze , jest")
        #expect(punctuation.first?.suggestion == "Dobrze, jest")
        #expect(report.examples(for: .style).isEmpty)
    }

    @Test("English summary uses natural plural forms")
    func englishPlurals() {
        let now = makeDate(2026, 12, 23, 12)
        func report(count: Int) -> WeeklyCoachingReport {
            let corrections = (0..<count).map { index in
                correction(
                    "Zdanie \(index)",
                    "Zdanie \(index).",
                    category: .punctuation,
                    at: makeDate(2026, 12, 22, 10, index)
                )
            }
            return CoachingReportGenerator.generate(
                corrections: corrections,
                generatedAt: now,
                trigger: .onDemand,
                language: .polish,
                calendar: calendar
            )
        }
        #expect(report(count: 1).summary.contains("You accepted 1 Polish correction in the last 7 days."))
        #expect(report(count: 2).summary.contains("You accepted 2 Polish corrections in the last 7 days."))
        #expect(report(count: 5).summary.contains("You accepted 5 Polish corrections in the last 7 days."))
    }

    @Test("Trigger labels use English copy")
    func triggerTitles() {
        #expect(CoachingTrigger.scheduled.title == "Weekly schedule")
        #expect(CoachingTrigger.onDemand.title == "On demand")
    }

    @Test("Legacy report JSON without examples still decodes")
    func legacyReportDecoding() throws {
        let json = """
            {
              "generatedAt": 0,
              "periodStart": 0,
              "periodEnd": 0,
              "trigger": "onDemand",
              "totalAccepted": 0,
              "categoryCounts": [],
              "recurringEdits": [],
              "summary": "stary raport",
              "tips": []
            }
            """
        let report = try JSONDecoder().decode(WeeklyCoachingReport.self, from: Data(json.utf8))
        #expect(report.categoryExamples.isEmpty)
        #expect(report.summary == "stary raport")
        let encoded = try JSONEncoder().encode(report)
        let decoded = try JSONDecoder().decode(WeeklyCoachingReport.self, from: encoded)
        #expect(decoded == report)
    }

    @Test("Previously stored Polish reports decode with English generated copy and preserved examples")
    func legacyPolishReportDecoding() throws {
        let json = """
            {
              "generatedAt": 0,
              "periodStart": 0,
              "periodEnd": 0,
              "trigger": "scheduled",
              "totalAccepted": 3,
              "categoryCounts": [
                {"category": "inflection", "count": 2},
                {"category": "loanword", "count": 1}
              ],
              "recurringEdits": [
                {
                  "original": "Wczoraj poszłem do sklepu.",
                  "suggestion": "Wczoraj poszedłem do sklepu.",
                  "category": "inflection",
                  "count": 2,
                  "lastSeen": 0
                }
              ],
              "summary": "W ciągu ostatnich 7 dni przyjęto 3 poprawki w języku polskim. Najczęstsza kategoria to Fleksja (2 poprawki). Ten sam wzorzec powtórzył się 2 razy: „Wczoraj poszłem do sklepu.” → „Wczoraj poszedłem do sklepu.”.",
              "tips": [
                {
                  "category": "inflection",
                  "text": "Dopasuj przypadek, rodzaj i liczbę końcówek; przeczytaj ponownie pary rzeczownik–przymiotnik. Ten wzorzec powtórzył się w tym tygodniu 2 razy — zwolnij, gdy go zauważysz."
                },
                {
                  "category": "loanword",
                  "text": "Zastępuj angielskie i ukraińskie wtrącenia polskimi słowami, gdy znaczenie pozostaje jasne."
                }
              ],
              "categoryExamples": [
                {
                  "category": "inflection",
                  "examples": [
                    {
                      "original": "Wczoraj poszłem do sklepu.",
                      "suggestion": "Wczoraj poszedłem do sklepu."
                    }
                  ]
                }
              ]
            }
            """
        let report = try JSONDecoder().decode(WeeklyCoachingReport.self, from: Data(json.utf8))
        #expect(report.trigger == .scheduled)
        #expect(report.summary.contains("You accepted 3 Polish corrections in the last 7 days."))
        #expect(!report.summary.contains("Najczęstsza"))
        #expect(report.summary.contains("The most frequent category was Inflection (2)."))
        let recurringSummary =
            "The same edit recurred 2 times: \"Wczoraj poszłem do sklepu.\" → \"Wczoraj poszedłem do sklepu.\"."
        #expect(report.summary.contains(recurringSummary))
        #expect(report.tips.count == 2)
        #expect(report.tips[0].text.contains("Match case, gender, and number endings"))
        #expect(!report.tips[0].text.contains("Dopasuj"))
        #expect(report.tips[0].text.contains("This pattern recurred 2 times this week"))
        #expect(report.tips[1].text.contains("Legacy category"))
        let examples = report.examples(for: .inflection)
        #expect(examples.count == 1)
        #expect(examples.first?.original == "Wczoraj poszłem do sklepu.")
        #expect(examples.first?.suggestion == "Wczoraj poszedłem do sklepu.")
        #expect(report.recurringEdits.first?.original == "Wczoraj poszłem do sklepu.")
        let roundTrip = try JSONDecoder().decode(WeeklyCoachingReport.self, from: try JSONEncoder().encode(report))
        #expect(roundTrip == report)
    }

    @Test("Previously stored empty Polish report decodes with English summary and tip")
    func legacyPolishEmptyReportDecoding() throws {
        let json = """
            {
              "generatedAt": 0,
              "periodStart": 0,
              "periodEnd": 0,
              "trigger": "onDemand",
              "totalAccepted": 0,
              "categoryCounts": [],
              "recurringEdits": [],
              "summary": "Brak przyjętych poprawek w ostatnich 7 dniach. Pisz dalej po polsku — pierwsza zaakceptowana poprawka rozpocznie kolejny raport.",
              "tips": [
                {
                  "category": "style",
                  "text": "Przeczytaj każde zdanie raz przed wysłaniem; zaakceptowane poprawki ukształtują przyszły raport."
                }
              ]
            }
            """
        let report = try JSONDecoder().decode(WeeklyCoachingReport.self, from: Data(json.utf8))
        #expect(report.summary.contains("No accepted corrections in the last 7 days."))
        #expect(report.tips.count == 1)
        #expect(report.tips[0].text.contains("Reread each sentence once before sending"))
        #expect(report.categoryExamples.isEmpty)
    }

    @Test("Legacy decoding preserves custom summaries and tips")
    func legacyCustomCopyPreserved() throws {
        let json = """
            {
              "generatedAt": 0,
              "periodStart": 0,
              "periodEnd": 0,
              "trigger": "onDemand",
              "totalAccepted": 1,
              "categoryCounts": [{"category": "style", "count": 1}],
              "recurringEdits": [],
              "summary": "Custom note kept as stored.",
              "tips": [{"category": "style", "text": "Keep this custom tip."}]
            }
            """
        let report = try JSONDecoder().decode(WeeklyCoachingReport.self, from: Data(json.utf8))
        #expect(report.summary == "Custom note kept as stored.")
        #expect(report.tips.count == 1)
        #expect(report.tips.first?.text == "Keep this custom tip.")
    }

    @Test("Sunday 19:00 local occurrence is computed before and after the boundary")
    func sundayBoundary() {
        // 2026-12-20 is a Sunday.
        let saturday = makeDate(2026, 12, 19, 23, 59)
        let sundayBefore = makeDate(2026, 12, 20, 18, 59)
        let sundayAt = makeDate(2026, 12, 20, 19, 0)
        let sundayAfter = makeDate(2026, 12, 20, 19, 1)
        let wednesday = makeDate(2026, 12, 23, 12, 0)

        #expect(
            CoachingSchedule.latestOccurrence(onOrBefore: saturday, calendar: calendar) == makeDate(2026, 12, 13, 19, 0)
        )
        #expect(CoachingSchedule.nextOccurrence(after: saturday, calendar: calendar) == makeDate(2026, 12, 20, 19, 0))

        #expect(
            CoachingSchedule.latestOccurrence(onOrBefore: sundayBefore, calendar: calendar)
                == makeDate(2026, 12, 13, 19, 0))
        #expect(
            CoachingSchedule.nextOccurrence(after: sundayBefore, calendar: calendar) == makeDate(2026, 12, 20, 19, 0))

        #expect(CoachingSchedule.latestOccurrence(onOrBefore: sundayAt, calendar: calendar) == sundayAt)
        #expect(CoachingSchedule.nextOccurrence(after: sundayAt, calendar: calendar) == makeDate(2026, 12, 27, 19, 0))

        #expect(CoachingSchedule.latestOccurrence(onOrBefore: sundayAfter, calendar: calendar) == sundayAt)
        #expect(
            CoachingSchedule.nextOccurrence(after: sundayAfter, calendar: calendar) == makeDate(2026, 12, 27, 19, 0))

        #expect(CoachingSchedule.latestOccurrence(onOrBefore: wednesday, calendar: calendar) == sundayAt)
        #expect(CoachingSchedule.nextOccurrence(after: wednesday, calendar: calendar) == makeDate(2026, 12, 27, 19, 0))
    }

    @Test("Sunday schedule keeps wall-clock 19:00 across DST changes")
    func dstChanges() {
        let springBefore = makeDate(2026, 3, 22, 19, 0)  // CET
        let springAfter = CoachingSchedule.nextOccurrence(after: springBefore, calendar: calendar)
        #expect(calendar.component(.hour, from: springAfter) == 19)
        #expect(calendar.component(.day, from: springAfter) == 29)
        #expect(Int(springAfter.timeIntervalSince(springBefore)) == 7 * 86_400 - 3_600)

        let fallBefore = makeDate(2026, 10, 18, 19, 0)  // CEST
        let fallAfter = CoachingSchedule.nextOccurrence(after: fallBefore, calendar: calendar)
        #expect(calendar.component(.hour, from: fallAfter) == 19)
        #expect(calendar.component(.day, from: fallAfter) == 25)
        #expect(Int(fallAfter.timeIntervalSince(fallBefore)) == 7 * 86_400 + 3_600)

        #expect(CoachingSchedule.latestOccurrence(onOrBefore: fallAfter, calendar: calendar) == fallAfter)
    }

    @Test("Service generates on-demand and one scheduled report per Sunday slot")
    func serviceScheduling() throws {
        let store = try HistoryStore(path: ":memory:")
        let service = CoachingService(store: store)
        let now = makeDate(2026, 12, 23, 12)
        try store.recordAccepted(
            original: "Wczoraj poszłem do sklepu.",
            suggestion: "Wczoraj poszedłem do sklepu.",
            explanation: "x",
            category: .inflection,
            edits: TextDiff.edits(original: "Wczoraj poszłem do sklepu.", suggestion: "Wczoraj poszedłem do sklepu."),
            appBundleID: "com.example.Writer",
            at: makeDate(2026, 12, 22, 10)
        )

        let scheduled = try #require(try service.generateScheduledIfDue(now: now, calendar: calendar))
        #expect(scheduled.trigger == .scheduled)
        #expect(scheduled.totalAccepted == 1)
        #expect(try service.generateScheduledIfDue(now: makeDate(2026, 12, 23, 13), calendar: calendar) == nil)

        let onDemand = try service.generateNow(now: makeDate(2026, 12, 24, 9), calendar: calendar)
        #expect(onDemand.trigger == .onDemand)
        #expect(onDemand.totalAccepted == 1)
        #expect(try service.generateScheduledIfDue(now: makeDate(2026, 12, 24, 10), calendar: calendar) == nil)

        let nextWeek = try #require(
            try service.generateScheduledIfDue(now: makeDate(2026, 12, 27, 19, 5), calendar: calendar)
        )
        #expect(nextWeek.trigger == .scheduled)
        #expect(nextWeek.totalAccepted == 1)
        #expect(try service.generateScheduledIfDue(now: makeDate(2026, 12, 27, 19, 6), calendar: calendar) == nil)

        let reports = try service.reports()
        #expect(reports.count == 3)
        #expect(
            service.nextScheduledDate(after: makeDate(2026, 12, 23, 12), calendar: calendar)
                == makeDate(2026, 12, 27, 19, 0))
    }

    @Test("Weekly coaching services bound corrections to the seven-day window")
    func serviceWindowBoundary() throws {
        let store = try HistoryStore(path: ":memory:")
        let service = CoachingService(store: store)
        let now = makeDate(2026, 12, 23, 12)
        func record(_ original: String, _ suggestion: String, category: MistakeCategory, at timestamp: Date) throws {
            try store.recordAccepted(
                original: original,
                suggestion: suggestion,
                explanation: "x",
                category: category,
                edits: TextDiff.edits(original: original, suggestion: suggestion),
                at: timestamp
            )
        }
        try record("Stare zdanie", "Stare zdanie.", category: .punctuation, at: makeDate(2026, 12, 16, 23, 59))
        try record("Pierwszy dzien", "Pierwszy dzień.", category: .spelling, at: makeDate(2026, 12, 17, 0, 0))
        try record("Ostatnie zdanie", "Ostatnie zdanie.", category: .style, at: makeDate(2026, 12, 23, 12, 0))
        try record("Przyszle zdanie", "Przyszłe zdanie.", category: .loanword, at: makeDate(2026, 12, 23, 12, 1))

        let onDemand = try service.generateNow(now: now, calendar: calendar)
        #expect(onDemand.periodStart == makeDate(2026, 12, 17, 0, 0))
        #expect(onDemand.periodEnd == now)
        #expect(onDemand.totalAccepted == 2)
        #expect(onDemand.count(for: .spelling) == 1)
        #expect(onDemand.count(for: .style) == 1)
        #expect(onDemand.count(for: .punctuation) == 0)
        #expect(onDemand.count(for: .loanword) == 0)

        let scheduled = try #require(try service.generateScheduledIfDue(now: now, calendar: calendar))
        #expect(scheduled.periodStart == makeDate(2026, 12, 17, 0, 0))
        #expect(scheduled.periodEnd == now)
        #expect(scheduled.totalAccepted == 2)
        #expect(scheduled.count(for: .spelling) == 1)
        #expect(scheduled.count(for: .style) == 1)
        #expect(scheduled.count(for: .punctuation) == 0)
        #expect(scheduled.count(for: .loanword) == 0)
    }

    @Test("Coaching services do not load corrupt corrections outside the seven-day window")
    func serviceSkipsCorruptRowsOutsideWindow() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("reed-coaching-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("history.sqlite")

        let now = makeDate(2026, 12, 23, 12)
        let store = try HistoryStore(url: url)
        try seedCorruptCorrectionRow(at: url, timestamp: makeDate(2026, 12, 10, 10))
        try store.recordAccepted(
            original: "Wczoraj poszłem do sklepu.",
            suggestion: "Wczoraj poszedłem do sklepu.",
            explanation: "x",
            category: .inflection,
            edits: TextDiff.edits(
                original: "Wczoraj poszłem do sklepu.",
                suggestion: "Wczoraj poszedłem do sklepu."
            ),
            at: makeDate(2026, 12, 22, 10)
        )

        #expect(throws: HistoryStoreError.corruptData) {
            _ = try store.fetchCorrections(range: .allTime)
        }

        let service = CoachingService(store: store)
        let onDemand = try service.generateNow(now: now, calendar: calendar)
        #expect(onDemand.trigger == .onDemand)
        #expect(onDemand.totalAccepted == 1)
        #expect(onDemand.count(for: .inflection) == 1)

        let scheduled = try #require(try service.generateScheduledIfDue(now: now, calendar: calendar))
        #expect(scheduled.trigger == .scheduled)
        #expect(scheduled.totalAccepted == 1)
        #expect(scheduled.count(for: .inflection) == 1)
    }
}
