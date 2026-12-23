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
        tips: [CoachingTip]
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
            tips: tips
        )
    }

    public func count(for category: MistakeCategory) -> Int {
        categoryCounts.first { $0.category == category }?.count ?? 0
    }

    public var topCategory: CategoryCount? { categoryCounts.first }
}

public enum CoachingReportGenerator {
    public static func generate(
        corrections: [AcceptedCorrection],
        generatedAt: Date,
        trigger: CoachingTrigger,
        calendar: Calendar = .current
    ) -> WeeklyCoachingReport {
        let periodEnd = generatedAt
        let periodStart =
            calendar.date(byAdding: .day, value: -7, to: generatedAt)
            ?? generatedAt.addingTimeInterval(-7 * 86_400)
        let recent = corrections.filter { $0.timestamp >= periodStart && $0.timestamp <= periodEnd }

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

        let summary: String
        if recent.isEmpty {
            summary =
                "No accepted corrections in the last 7 days. Keep writing in Polish; your next accepted fix will start the next report."
        } else {
            let total = recent.count
            let correctionWord = total == 1 ? "correction" : "corrections"
            var text = "You accepted \(total) Polish \(correctionWord) in the last 7 days."
            if let top = categoryCounts.first {
                text += " The most frequent category was \(top.category.title) (\(top.count))."
            }
            if let repeated = recurring.first {
                text +=
                    " The same edit recurred \(repeated.count) times: „\(repeated.original)” → „\(repeated.suggestion)”."
            }
            summary = text
        }

        var tips: [CoachingTip] = []
        for item in categoryCounts {
            let repeatCount =
                recurring
                .filter { $0.category == item.category }
                .reduce(0) { $0 + $1.count }
            var text = item.category.tip
            if repeatCount > 1 {
                text += " This pattern recurred \(repeatCount) times this week; slow down when you see it."
            }
            tips.append(CoachingTip(category: item.category, text: text))
        }
        if tips.isEmpty {
            tips = [
                CoachingTip(
                    category: .style,
                    text: "Reread each sentence once before sending; accepted fixes will shape next week's report."
                )
            ]
        }

        return WeeklyCoachingReport(
            generatedAt: generatedAt,
            periodStart: periodStart,
            periodEnd: periodEnd,
            trigger: trigger,
            totalAccepted: recent.count,
            categoryCounts: categoryCounts,
            recurringEdits: recurring,
            summary: summary,
            tips: tips
        )
    }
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

    public func reports(limit: Int = 20) throws -> [WeeklyCoachingReport] {
        try store.fetchReports(limit: limit)
    }

    public func generateNow(
        now: Date = Date(),
        calendar: Calendar = .current
    ) throws -> WeeklyCoachingReport {
        let corrections = try store.fetchCorrections(range: .allTime, now: now, calendar: calendar)
        let report = CoachingReportGenerator.generate(
            corrections: corrections,
            generatedAt: now,
            trigger: .onDemand,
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
        let corrections = try store.fetchCorrections(range: .allTime, now: now, calendar: calendar)
        let report = CoachingReportGenerator.generate(
            corrections: corrections,
            generatedAt: now,
            trigger: .scheduled,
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
