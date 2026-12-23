import Foundation

public enum InsightRange: String, CaseIterable, Codable, Equatable, Sendable {
    case last7Days
    case last30Days
    case allTime

    public var title: String {
        switch self {
        case .last7Days: return "Last 7 Days"
        case .last30Days: return "Last 30 Days"
        case .allTime: return "All Time"
        }
    }

    public var days: Int? {
        switch self {
        case .last7Days: return 7
        case .last30Days: return 30
        case .allTime: return nil
        }
    }
}

public struct InsightBucket: Equatable, Sendable {
    public let start: Date
    public let count: Int

    public init(start: Date, count: Int) {
        self.start = start
        self.count = count
    }
}

public struct RecurringEdit: Codable, Equatable, Sendable, Identifiable {
    public let original: String
    public let suggestion: String
    public let category: MistakeCategory
    public let count: Int
    public let lastSeen: Date

    public var id: String { "\(original)\u{1F}\(suggestion)" }

    public init(
        original: String,
        suggestion: String,
        category: MistakeCategory,
        count: Int,
        lastSeen: Date
    ) {
        self.original = original
        self.suggestion = suggestion
        self.category = category
        self.count = count
        self.lastSeen = lastSeen
    }
}

public struct InsightStats: Equatable, Sendable {
    public let totalAccepted: Int
    public let categoryCounts: [CategoryCount]
    public let recurringEdits: [RecurringEdit]
    public let buckets: [InsightBucket]

    public init(
        totalAccepted: Int,
        categoryCounts: [CategoryCount],
        recurringEdits: [RecurringEdit],
        buckets: [InsightBucket]
    ) {
        self.totalAccepted = totalAccepted
        self.categoryCounts = categoryCounts
        self.recurringEdits = recurringEdits
        self.buckets = buckets
    }

    public func count(for category: MistakeCategory) -> Int {
        categoryCounts.first { $0.category == category }?.count ?? 0
    }
}

public enum InsightsCalculator {
    public static func stats(
        corrections: [AcceptedCorrection],
        range: InsightRange,
        now: Date,
        calendar: Calendar = .current
    ) -> InsightStats {
        var counts: [MistakeCategory: Int] = [:]
        for correction in corrections {
            counts[correction.category, default: 0] += 1
        }
        let categoryCounts =
            counts
            .map { CategoryCount(category: $0.key, count: $0.value) }
            .sorted { lhs, rhs in
                if lhs.count != rhs.count { return lhs.count > rhs.count }
                return orderIndex(lhs.category) < orderIndex(rhs.category)
            }

        let recurring = recurringEdits(from: corrections)
        let buckets = makeBuckets(corrections: corrections, range: range, now: now, calendar: calendar)
        return InsightStats(
            totalAccepted: corrections.count,
            categoryCounts: categoryCounts,
            recurringEdits: recurring,
            buckets: buckets
        )
    }

    public static func recurringEdits(from corrections: [AcceptedCorrection]) -> [RecurringEdit] {
        struct Key: Hashable {
            let original: String
            let suggestion: String
        }

        var groups: [Key: (count: Int, lastSeen: Date, category: MistakeCategory)] = [:]
        for correction in corrections {
            let key = Key(original: correction.original, suggestion: correction.suggestion)
            if let existing = groups[key] {
                groups[key] = (
                    count: existing.count + 1,
                    lastSeen: max(existing.lastSeen, correction.timestamp),
                    category: existing.category
                )
            } else {
                groups[key] = (1, correction.timestamp, correction.category)
            }
        }

        return
            groups
            .compactMap { key, value -> RecurringEdit? in
                guard value.count >= 2 else { return nil }
                return RecurringEdit(
                    original: key.original,
                    suggestion: key.suggestion,
                    category: value.category,
                    count: value.count,
                    lastSeen: value.lastSeen
                )
            }
            .sorted { lhs, rhs in
                if lhs.count != rhs.count { return lhs.count > rhs.count }
                if lhs.lastSeen != rhs.lastSeen { return lhs.lastSeen > rhs.lastSeen }
                if lhs.original != rhs.original { return lhs.original < rhs.original }
                return lhs.suggestion < rhs.suggestion
            }
    }

    private static func orderIndex(_ category: MistakeCategory) -> Int {
        MistakeCategory.allCases.firstIndex(of: category) ?? 0
    }

    private static func makeBuckets(
        corrections: [AcceptedCorrection],
        range: InsightRange,
        now: Date,
        calendar: Calendar
    ) -> [InsightBucket] {
        switch range {
        case .last7Days:
            return dayBuckets(corrections: corrections, days: 7, now: now, calendar: calendar)
        case .last30Days:
            return dayBuckets(corrections: corrections, days: 30, now: now, calendar: calendar)
        case .allTime:
            return monthBuckets(corrections: corrections, now: now, calendar: calendar)
        }
    }

    private static func dayBuckets(
        corrections: [AcceptedCorrection],
        days: Int,
        now: Date,
        calendar: Calendar
    ) -> [InsightBucket] {
        let today = calendar.startOfDay(for: now)
        let starts: [Date] = (0..<days).reversed().compactMap { offset in
            calendar.date(byAdding: .day, value: -offset, to: today)
        }
        var counts = Dictionary(uniqueKeysWithValues: starts.map { ($0, 0) })
        for correction in corrections {
            let day = calendar.startOfDay(for: correction.timestamp)
            if counts[day] != nil { counts[day, default: 0] += 1 }
        }
        return starts.map { InsightBucket(start: $0, count: counts[$0] ?? 0) }
    }

    private static func monthBuckets(
        corrections: [AcceptedCorrection],
        now: Date,
        calendar: Calendar
    ) -> [InsightBucket] {
        let currentComponents = calendar.dateComponents([.year, .month], from: now)
        guard let currentMonth = calendar.date(from: currentComponents) else { return [] }
        var starts: [Date] = []
        for offset in (0..<12).reversed() {
            if let month = calendar.date(byAdding: .month, value: -offset, to: currentMonth) {
                starts.append(month)
            }
        }
        var counts = Dictionary(uniqueKeysWithValues: starts.map { ($0, 0) })
        for correction in corrections {
            let comps = calendar.dateComponents([.year, .month], from: correction.timestamp)
            if let month = calendar.date(from: comps), counts[month] != nil {
                counts[month, default: 0] += 1
            }
        }
        let buckets = starts.map { InsightBucket(start: $0, count: counts[$0] ?? 0) }
        if buckets.allSatisfy({ $0.count == 0 }), let last = buckets.last {
            return [last]
        }
        return buckets
    }
}
