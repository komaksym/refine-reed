import Foundation
import Testing

@testable import ReedCore

@Suite("Coaching reports and Sunday schedule")
struct CoachingTests {
    private let calendar = fixedCalendar()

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

    @Test("Weekly report summarizes the inclusive window, recurring edits and examples")
    func weeklyReportSummarizesWindow() {
        let now = makeDate(2026, 12, 23, 12)
        let corrections = [
            correction(
                "Stare zdanie",
                "Stare zdanie.",
                category: .punctuation,
                at: makeDate(2026, 12, 16, 23, 59)
            ),
            correction(
                "Pierwszy dzien",
                "Pierwszy dzień.",
                category: .spelling,
                at: makeDate(2026, 12, 17, 0, 0)
            ),
            correction(
                "Wczoraj poszłem do sklepu.",
                "Wczoraj poszedłem do sklepu.",
                category: .inflection,
                at: makeDate(2026, 12, 21, 10)
            ),
            correction(
                "Wczoraj poszłem do sklepu.",
                "Wczoraj poszedłem do sklepu.",
                category: .inflection,
                at: makeDate(2026, 12, 22, 10)
            ),
            correction("Zrób review tego", "Zrób przegląd tego", category: .loanword, at: makeDate(2026, 12, 22, 12)),
        ]

        let report = CoachingReportGenerator.generate(
            corrections: corrections,
            generatedAt: now,
            trigger: .onDemand,
            language: .polish,
            calendar: calendar
        )
        #expect(report.trigger == .onDemand)
        #expect(report.periodStart == makeDate(2026, 12, 17, 0, 0))
        #expect(report.periodEnd == now)
        #expect(report.totalAccepted == 4)
        #expect(report.count(for: .inflection) == 2)
        #expect(report.count(for: .loanword) == 1)
        #expect(report.count(for: .spelling) == 1)
        #expect(report.count(for: .punctuation) == 0)
        #expect(report.recurringEdits.count == 1)
        #expect(report.recurringEdits.first?.count == 2)
        #expect(report.summary.contains("You accepted 4 Polish corrections in the last 7 days."))
        #expect(report.summary.contains("The most frequent category was Inflection (2)."))
        #expect(report.summary.contains("The same edit recurred 2 times"))
        #expect(report.tips.first?.category == .inflection)
        #expect(report.tips.first?.text.contains("Match case, gender, and number endings") == true)
        #expect(report.examples(for: .inflection).first?.original == "Wczoraj poszłem do sklepu.")
        #expect(report.examples(for: .punctuation).isEmpty)

        let empty = CoachingReportGenerator.generate(
            corrections: [],
            generatedAt: now,
            trigger: .scheduled,
            calendar: calendar
        )
        #expect(empty.totalAccepted == 0)
        #expect(empty.summary.contains("No accepted corrections in the last 7 days"))
        #expect(empty.tips.count == 1)
    }

    @Test("Sunday 19:00 schedule survives DST and generates at most one report per slot")
    func sundayScheduleAndService() throws {
        let springBefore = makeDate(2026, 3, 22, 19, 0)
        let springAfter = CoachingSchedule.nextOccurrence(after: springBefore, calendar: calendar)
        #expect(calendar.component(.hour, from: springAfter) == 19)
        #expect(calendar.component(.day, from: springAfter) == 29)
        #expect(Int(springAfter.timeIntervalSince(springBefore)) == 7 * 86_400 - 3_600)

        let fallBefore = makeDate(2026, 10, 18, 19, 0)
        let fallAfter = CoachingSchedule.nextOccurrence(after: fallBefore, calendar: calendar)
        #expect(calendar.component(.hour, from: fallAfter) == 19)
        #expect(calendar.component(.day, from: fallAfter) == 25)
        #expect(Int(fallAfter.timeIntervalSince(fallBefore)) == 7 * 86_400 + 3_600)
        #expect(CoachingSchedule.latestOccurrence(onOrBefore: fallAfter, calendar: calendar) == fallAfter)

        let store = try HistoryStore(path: ":memory:")
        let service = CoachingService(store: store)
        try store.recordAccepted(
            original: "Wczoraj poszłem do sklepu.",
            suggestion: "Wczoraj poszedłem do sklepu.",
            explanation: "x",
            category: .inflection,
            edits: TextDiff.edits(original: "Wczoraj poszłem do sklepu.", suggestion: "Wczoraj poszedłem do sklepu."),
            appBundleID: "com.example.Writer",
            at: makeDate(2026, 12, 22, 10)
        )

        let scheduled = try #require(
            try service.generateScheduledIfDue(now: makeDate(2026, 12, 23, 12), calendar: calendar)
        )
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
        #expect(try service.reports().count == 3)
        #expect(
            service.nextScheduledDate(after: makeDate(2026, 12, 23, 12), calendar: calendar)
                == makeDate(2026, 12, 27, 19, 0)
        )
    }
}
