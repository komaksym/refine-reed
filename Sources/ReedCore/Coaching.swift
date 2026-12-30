import Foundation

public enum CoachingTrigger: String, Codable, Equatable, Sendable {
    case scheduled
    case onDemand

    public var title: String {
        switch self {
        case .scheduled: return "Weekly schedule"
        case .onDemand: return "On demand"
        }
    }
}

public struct CategoryCount: Codable, Equatable, Sendable, Identifiable {
    public let category: MistakeCategory
    public let count: Int

    public var id: String { category.rawValue }

    public init(category: MistakeCategory, count: Int) {
        self.category = category
        self.count = count
    }
}

public struct CoachingTip: Codable, Equatable, Sendable {
    public let category: MistakeCategory
    public let text: String

    public init(category: MistakeCategory, text: String) {
        self.category = category
        self.text = text
    }
}

public struct CoachingExample: Codable, Equatable, Sendable, Identifiable {
    public let original: String
    public let suggestion: String

    public var id: String { "\(original)\u{1F}\(suggestion)" }

    public init(original: String, suggestion: String) {
        self.original = original
        self.suggestion = suggestion
    }
}

public struct CategoryExamples: Codable, Equatable, Sendable, Identifiable {
    public let category: MistakeCategory
    public let examples: [CoachingExample]

    public var id: String { category.rawValue }

    public init(category: MistakeCategory, examples: [CoachingExample]) {
        self.category = category
        self.examples = examples
    }
}

public struct WeeklyCoachingReport: Codable, Equatable, Sendable, Identifiable {
    public let id: Int64?
    public let generatedAt: Date
    public let periodStart: Date
    public let periodEnd: Date
    public let trigger: CoachingTrigger
    public let totalAccepted: Int
    public let categoryCounts: [CategoryCount]
    public let recurringEdits: [RecurringEdit]
    public let summary: String
    public let tips: [CoachingTip]
    public let categoryExamples: [CategoryExamples]
    public let language: LanguageFilter

    private enum CodingKeys: String, CodingKey {
        case id, generatedAt, periodStart, periodEnd, trigger, totalAccepted
        case categoryCounts, recurringEdits, summary, tips, categoryExamples, language
    }

    public init(
        id: Int64? = nil,
        generatedAt: Date,
        periodStart: Date,
        periodEnd: Date,
        trigger: CoachingTrigger,
        totalAccepted: Int,
        categoryCounts: [CategoryCount],
        recurringEdits: [RecurringEdit],
        summary: String,
        tips: [CoachingTip],
        categoryExamples: [CategoryExamples] = [],
        language: LanguageFilter = .polish
    ) {
        self.id = id
        self.generatedAt = generatedAt
        self.periodStart = periodStart
        self.periodEnd = periodEnd
        self.trigger = trigger
        self.totalAccepted = totalAccepted
        self.categoryCounts = categoryCounts
        self.recurringEdits = recurringEdits
        self.summary = summary
        self.tips = tips
        self.categoryExamples = categoryExamples
        self.language = language
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(Int64.self, forKey: .id)
        generatedAt = try container.decode(Date.self, forKey: .generatedAt)
        periodStart = try container.decode(Date.self, forKey: .periodStart)
        periodEnd = try container.decode(Date.self, forKey: .periodEnd)
        trigger = try container.decode(CoachingTrigger.self, forKey: .trigger)
        totalAccepted = try container.decode(Int.self, forKey: .totalAccepted)
        categoryCounts = try container.decode([CategoryCount].self, forKey: .categoryCounts)
        recurringEdits = try container.decode([RecurringEdit].self, forKey: .recurringEdits)
        let decodedLanguage =
            try container.decodeIfPresent(LanguageFilter.self, forKey: .language) ?? .polish
        language = decodedLanguage
        summary = CoachingReportCopy.localizedSummaryIfLegacy(
            try container.decode(String.self, forKey: .summary),
            totalAccepted: totalAccepted,
            categoryCounts: categoryCounts,
            recurringEdits: recurringEdits,
            language: decodedLanguage
        )
        tips = CoachingReportCopy.localizedTipsIfLegacy(
            try container.decode([CoachingTip].self, forKey: .tips),
            recurringEdits: recurringEdits,
            language: decodedLanguage
        )
        categoryExamples =
            try container.decodeIfPresent([CategoryExamples].self, forKey: .categoryExamples) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(id, forKey: .id)
        try container.encode(generatedAt, forKey: .generatedAt)
        try container.encode(periodStart, forKey: .periodStart)
        try container.encode(periodEnd, forKey: .periodEnd)
        try container.encode(trigger, forKey: .trigger)
        try container.encode(totalAccepted, forKey: .totalAccepted)
        try container.encode(categoryCounts, forKey: .categoryCounts)
        try container.encode(recurringEdits, forKey: .recurringEdits)
        try container.encode(summary, forKey: .summary)
        try container.encode(tips, forKey: .tips)
        try container.encode(categoryExamples, forKey: .categoryExamples)
        try container.encode(language, forKey: .language)
    }

    public func withID(_ id: Int64?) -> WeeklyCoachingReport {
        WeeklyCoachingReport(
            id: id,
            generatedAt: generatedAt,
            periodStart: periodStart,
            periodEnd: periodEnd,
            trigger: trigger,
            totalAccepted: totalAccepted,
            categoryCounts: categoryCounts,
            recurringEdits: recurringEdits,
            summary: summary,
            tips: tips,
            categoryExamples: categoryExamples,
            language: language
        )
    }

    public func withLanguage(_ language: LanguageFilter) -> WeeklyCoachingReport {
        WeeklyCoachingReport(
            id: id,
            generatedAt: generatedAt,
            periodStart: periodStart,
            periodEnd: periodEnd,
            trigger: trigger,
            totalAccepted: totalAccepted,
            categoryCounts: categoryCounts,
            recurringEdits: recurringEdits,
            summary: summary,
            tips: tips,
            categoryExamples: categoryExamples,
            language: language
        )
    }

    public func count(for category: MistakeCategory) -> Int {
        categoryCounts.first { $0.category == category }?.count ?? 0
    }

    public func examples(for category: MistakeCategory) -> [CoachingExample] {
        categoryExamples.first { $0.category == category }?.examples ?? []
    }

    public var topCategory: CategoryCount? { categoryCounts.uniqueLeader }
}

public enum CoachingReportGenerator {
    public static func generate(
        corrections: [AcceptedCorrection],
        generatedAt: Date,
        trigger: CoachingTrigger,
        language: LanguageFilter = .all,
        calendar: Calendar = .current
    ) -> WeeklyCoachingReport {
        let periodEnd = generatedAt
        let periodStart =
            InsightRange.last7Days.windowStart(now: generatedAt, calendar: calendar)
            ?? generatedAt.addingTimeInterval(-6 * 86_400)
        let recent = corrections.filter { correction in
            guard correction.timestamp >= periodStart && correction.timestamp <= periodEnd else {
                return false
            }
            if let requiredLanguage = language.language {
                return correction.language == requiredLanguage
            }
            return true
        }

        var counts: [MistakeCategory: Int] = [:]
        for correction in recent {
            counts[correction.category, default: 0] += 1
        }
        let categoryCounts =
            counts
            .map { CategoryCount(category: $0.key, count: $0.value) }
            .sorted { lhs, rhs in
                if lhs.count != rhs.count { return lhs.count > rhs.count }
                let lhsIndex = MistakeCategory.allCases.firstIndex(of: lhs.category) ?? 0
                let rhsIndex = MistakeCategory.allCases.firstIndex(of: rhs.category) ?? 0
                return lhsIndex < rhsIndex
            }
        let recurring = InsightsCalculator.recurringEdits(from: recent)
        let examples = categoryExamples(from: recent, orderedCategories: categoryCounts)

        let summary = CoachingReportCopy.summary(
            totalAccepted: recent.count,
            categoryCounts: categoryCounts,
            recurringEdits: recurring,
            language: language
        )
        let tips = CoachingReportCopy.tips(
            categoryCounts: categoryCounts,
            recurringEdits: recurring,
            language: language
        )

        return WeeklyCoachingReport(
            generatedAt: generatedAt,
            periodStart: periodStart,
            periodEnd: periodEnd,
            trigger: trigger,
            totalAccepted: recent.count,
            categoryCounts: categoryCounts,
            recurringEdits: recurring,
            summary: summary,
            tips: tips,
            categoryExamples: examples,
            language: language
        )
    }

    private struct ExampleKey: Hashable {
        let category: MistakeCategory
        let original: String
        let suggestion: String
    }

    private static func categoryExamples(
        from corrections: [AcceptedCorrection],
        orderedCategories: [CategoryCount]
    ) -> [CategoryExamples] {
        var grouped: [ExampleKey: (count: Int, lastSeen: Date)] = [:]
        for correction in corrections {
            let original = correction.original.trimmingCharacters(in: .whitespacesAndNewlines)
            let suggestion = correction.suggestion.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !original.isEmpty, !suggestion.isEmpty, original != suggestion else { continue }
            let key = ExampleKey(
                category: correction.category,
                original: original,
                suggestion: suggestion
            )
            if let existing = grouped[key] {
                grouped[key] = (
                    count: existing.count + 1,
                    lastSeen: max(existing.lastSeen, correction.timestamp)
                )
            } else {
                grouped[key] = (count: 1, lastSeen: correction.timestamp)
            }
        }

        return orderedCategories.compactMap { item in
            let examples =
                grouped
                .filter { $0.key.category == item.category }
                .sorted { lhs, rhs in
                    if lhs.value.count != rhs.value.count { return lhs.value.count > rhs.value.count }
                    if lhs.value.lastSeen != rhs.value.lastSeen { return lhs.value.lastSeen > rhs.value.lastSeen }
                    if lhs.key.original != rhs.key.original { return lhs.key.original < rhs.key.original }
                    return lhs.key.suggestion < rhs.key.suggestion
                }
                .prefix(3)
                .map { CoachingExample(original: $0.key.original, suggestion: $0.key.suggestion) }
            guard !examples.isEmpty else { return nil }
            return CategoryExamples(category: item.category, examples: Array(examples))
        }
    }
}

extension Array where Element == CategoryCount {
    public var uniqueLeader: CategoryCount? {
        guard let top = first, dropFirst().first?.count != top.count else { return nil }
        return top
    }
}

enum CoachingReportCopy {
    static func summary(
        totalAccepted: Int,
        categoryCounts: [CategoryCount],
        recurringEdits: [RecurringEdit],
        language: LanguageFilter = .all
    ) -> String {
        guard totalAccepted > 0 else {
            return
                "No accepted corrections in the last 7 days. Keep writing in Polish or English; your next accepted fix will start the next report."
        }
        let correctionWord = totalAccepted == 1 ? "correction" : "corrections"
        let scopePhrase: String
        switch language {
        case .all: scopePhrase = correctionWord
        case .polish: scopePhrase = "Polish \(correctionWord)"
        case .english: scopePhrase = "English \(correctionWord)"
        }
        var text = "You accepted \(totalAccepted) \(scopePhrase) in the last 7 days."
        if let top = categoryCounts.uniqueLeader {
            text += " The most frequent category was \(top.category.displayTitle(for: language)) (\(top.count))."
        }
        if let repeated = recurringEdits.first {
            text +=
                " The same edit recurred \(repeated.count) times: \"\(repeated.original)\" → \"\(repeated.suggestion)\"."
        }
        return text
    }

    static func tips(
        categoryCounts: [CategoryCount],
        recurringEdits: [RecurringEdit],
        language: LanguageFilter = .all
    ) -> [CoachingTip] {
        guard !categoryCounts.isEmpty else {
            return [
                CoachingTip(
                    category: .style,
                    text: "Reread each sentence once before sending; accepted fixes will shape next week's report."
                )
            ]
        }
        return categoryCounts.map { item in
            tip(
                for: item.category,
                repeatCount: patternRepeatCount(for: item.category, in: recurringEdits),
                language: language
            )
        }
    }

    static func localizedSummaryIfLegacy(
        _ summary: String,
        totalAccepted: Int,
        categoryCounts: [CategoryCount],
        recurringEdits: [RecurringEdit],
        language: LanguageFilter = .polish
    ) -> String {
        let trimmed = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        guard legacyPolishSummaryPrefixes.contains(where: { trimmed.hasPrefix($0) }) else {
            return summary
        }
        return CoachingReportCopy.summary(
            totalAccepted: totalAccepted,
            categoryCounts: categoryCounts,
            recurringEdits: recurringEdits,
            language: language
        )
    }

    static func localizedTipsIfLegacy(
        _ tips: [CoachingTip],
        recurringEdits: [RecurringEdit],
        language: LanguageFilter = .polish
    ) -> [CoachingTip] {
        let fallback = CoachingReportCopy.tips(categoryCounts: [], recurringEdits: [], language: language).first
        return tips.map { tip in
            let trimmed = tip.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed == legacyPolishFallbackTip, let fallback {
                return CoachingTip(category: tip.category, text: fallback.text)
            }
            guard let legacyBase = legacyPolishTipsByCategory[tip.category] else { return tip }
            guard trimmed.hasPrefix(legacyBase) else { return tip }
            return CoachingReportCopy.tip(
                for: tip.category,
                repeatCount: patternRepeatCount(for: tip.category, in: recurringEdits),
                language: language
            )
        }
    }

    private static func patternRepeatCount(
        for category: MistakeCategory,
        in recurringEdits: [RecurringEdit]
    ) -> Int {
        recurringEdits
            .filter { $0.category == category }
            .reduce(0) { $0 + $1.count }
    }

    private static func tip(
        for category: MistakeCategory,
        repeatCount: Int,
        language: LanguageFilter
    ) -> CoachingTip {
        var text = category.displayTip(for: language)
        if repeatCount > 1 {
            text += " This pattern recurred \(repeatCount) times this week; slow down when you see it."
        }
        return CoachingTip(category: category, text: text)
    }

    /// Stored reports generated before the English UI carried Polish summaries and tips.
    private static let legacyPolishSummaryPrefixes = [
        "Brak przyjętych poprawek w ostatnich 7 dniach.",
        "W ciągu ostatnich 7 dni przyjęto ",
    ]

    private static let legacyPolishFallbackTip =
        "Przeczytaj każde zdanie raz przed wysłaniem; zaakceptowane poprawki ukształtują przyszły raport."

    private static let legacyPolishTipsByCategory: [MistakeCategory: String] = [
        .punctuation:
            "Sprawdzaj przecinki przed \u{201E}że\u{201D}, \u{201E}który\u{201D} i w zdaniach podrzędnych; nie stawiaj spacji przed znakami interpunkcyjnymi.",
        .spelling: "Uważaj na polskie znaki diakrytyczne oraz pary ó/u, rz/ż i ch/h.",
        .inflection:
            "Dopasuj przypadek, rodzaj i liczbę końcówek; przeczytaj ponownie pary rzeczownik–przymiotnik.",
        .syntax: "Układaj wyrazy w naturalnej kolejności po polsku i unikaj kalk z angielskiego.",
        .style: "Wybieraj krótkie, neutralne zdania i usuwaj zbędne wypełniacze.",
        .loanword: "Zastępuj angielskie i ukraińskie wtrącenia polskimi słowami, gdy znaczenie pozostaje jasne.",
    ]
}

public enum CoachingSchedule {
    /// Most recent Sunday at 19:00 local time that is on or before `now`.
    public static func latestOccurrence(onOrBefore now: Date, calendar: Calendar = .current) -> Date {
        let weekday = calendar.component(.weekday, from: now)
        let daysSinceSunday = (weekday - 1 + 7) % 7
        var sunday = calendar.startOfDay(for: now)
        if daysSinceSunday > 0 {
            sunday = calendar.date(byAdding: .day, value: -daysSinceSunday, to: sunday) ?? sunday
        }
        var candidate = scheduledDate(onDayOf: sunday, calendar: calendar) ?? now
        if candidate > now {
            let previousSunday = calendar.date(byAdding: .day, value: -7, to: sunday) ?? sunday
            candidate = scheduledDate(onDayOf: previousSunday, calendar: calendar) ?? candidate
        }
        return candidate
    }

    /// Next Sunday at 19:00 local time strictly after `now`.
    public static func nextOccurrence(after now: Date, calendar: Calendar = .current) -> Date {
        let latest = latestOccurrence(onOrBefore: now, calendar: calendar)
        if latest > now { return latest }
        let day = calendar.startOfDay(for: latest)
        let nextSunday = calendar.date(byAdding: .day, value: 7, to: day) ?? day
        return scheduledDate(onDayOf: nextSunday, calendar: calendar) ?? nextSunday
    }

    public static func isDue(
        now: Date,
        lastScheduledRun: Date?,
        calendar: Calendar = .current
    ) -> Bool {
        let occurrence = latestOccurrence(onOrBefore: now, calendar: calendar)
        guard let lastScheduledRun else { return true }
        return lastScheduledRun < occurrence
    }

    private static func scheduledDate(onDayOf day: Date, calendar: Calendar) -> Date? {
        var components = calendar.dateComponents([.year, .month, .day], from: day)
        components.hour = 19
        components.minute = 0
        components.second = 0
        return calendar.date(from: components)
    }
}

public struct CoachingService {
    private let store: HistoryStore

    public init(store: HistoryStore) {
        self.store = store
    }

    public func reports(
        limit: Int = 20,
        language: ProofreadingLanguage? = nil
    ) throws -> [WeeklyCoachingReport] {
        try store.fetchReports(limit: limit, language: language)
    }

    public func generateNow(
        language: LanguageFilter = .all,
        now: Date = Date(),
        calendar: Calendar = .current
    ) throws -> WeeklyCoachingReport {
        let corrections = try store.fetchCorrections(
            range: .last7Days,
            language: language.language,
            now: now,
            calendar: calendar
        )
        let report = CoachingReportGenerator.generate(
            corrections: corrections,
            generatedAt: now,
            trigger: .onDemand,
            language: language,
            calendar: calendar
        )
        return try store.saveReport(report)
    }

    /// Generates one report per Sunday 19:00 local slot, catching up if the app was closed.
    public func generateScheduledIfDue(
        now: Date = Date(),
        calendar: Calendar = .current
    ) throws -> WeeklyCoachingReport? {
        let occurrence = CoachingSchedule.latestOccurrence(onOrBefore: now, calendar: calendar)
        if let last = try store.latestReportDate(trigger: .scheduled), last >= occurrence {
            return nil
        }
        let corrections = try store.fetchCorrections(range: .last7Days, now: now, calendar: calendar)
        let report = CoachingReportGenerator.generate(
            corrections: corrections,
            generatedAt: now,
            trigger: .scheduled,
            language: .all,
            calendar: calendar
        )
        return try store.saveReport(report)
    }

    public func nextScheduledDate(
        after now: Date = Date(),
        calendar: Calendar = .current
    ) -> Date {
        CoachingSchedule.nextOccurrence(after: now, calendar: calendar)
    }
}
