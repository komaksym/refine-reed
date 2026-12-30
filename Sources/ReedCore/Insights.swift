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

    /// Start of the first calendar day included in a bounded range, inclusive of today.
    public func windowStart(now: Date, calendar: Calendar = .current) -> Date? {
        guard let days else { return nil }
        let today = calendar.startOfDay(for: now)
        return calendar.date(byAdding: .day, value: -(days - 1), to: today)
    }
}

public enum ActivityMetric: String, CaseIterable, Codable, Equatable, Sendable {
    case sentencesChecked
    case wordsChecked
    case suggestionsDismissed
}

public struct ActivityEvent: Equatable, Sendable {
    public let timestamp: Date
    public let metric: ActivityMetric
    public let count: Int
    public let language: ProofreadingLanguage

    public init(
        timestamp: Date,
        metric: ActivityMetric,
        count: Int = 1,
        language: ProofreadingLanguage = .polish
    ) {
        self.timestamp = timestamp
        self.metric = metric
        self.count = count
        self.language = language
    }
}

public enum WordCounter {
    public static func count(in text: String) -> Int {
        var count = 0
        var inWord = false
        for character in text {
            if character.isLetter || character.isNumber {
                if !inWord {
                    count += 1
                    inWord = true
                }
            } else {
                inWord = false
            }
        }
        return count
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
    public let language: ProofreadingLanguage

    public var id: String { "\(language.rawValue)\u{1F}\(original)\u{1F}\(suggestion)" }

    private enum CodingKeys: String, CodingKey {
        case original, suggestion, category, count, lastSeen, language
    }

    public init(
        original: String,
        suggestion: String,
        category: MistakeCategory,
        count: Int,
        lastSeen: Date,
        language: ProofreadingLanguage = .polish
    ) {
        self.original = original
        self.suggestion = suggestion
        self.category = category
        self.count = count
        self.lastSeen = lastSeen
        self.language = language
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        original = try container.decode(String.self, forKey: .original)
        suggestion = try container.decode(String.self, forKey: .suggestion)
        category = try container.decode(MistakeCategory.self, forKey: .category)
        count = try container.decode(Int.self, forKey: .count)
        lastSeen = try container.decode(Date.self, forKey: .lastSeen)
        language = try container.decodeIfPresent(ProofreadingLanguage.self, forKey: .language) ?? .polish
    }
}

public struct InsightStats: Equatable, Sendable {
    public let totalAccepted: Int
    public let sentencesChecked: Int
    public let wordsChecked: Int
    public let suggestionsDismissed: Int
    public let categoryCounts: [CategoryCount]
    public let recurringEdits: [RecurringEdit]
    public let buckets: [InsightBucket]
    public let checkedBuckets: [InsightBucket]
    public let language: ProofreadingLanguage?

    public init(
        totalAccepted: Int,
        sentencesChecked: Int = 0,
        wordsChecked: Int = 0,
        suggestionsDismissed: Int = 0,
        categoryCounts: [CategoryCount],
        recurringEdits: [RecurringEdit],
        buckets: [InsightBucket],
        checkedBuckets: [InsightBucket] = [],
        language: ProofreadingLanguage? = nil
    ) {
        self.totalAccepted = totalAccepted
        self.sentencesChecked = sentencesChecked
        self.wordsChecked = wordsChecked
        self.suggestionsDismissed = suggestionsDismissed
        self.categoryCounts = categoryCounts
        self.recurringEdits = recurringEdits
        self.buckets = buckets
        self.checkedBuckets = checkedBuckets
        self.language = language
    }

    public var displayCategories: [MistakeCategory] {
        let nonZero = categoryCounts.map(\.category)
        let remaining = MistakeCategory.allCases.filter { category in
            count(for: category) == 0 && category != .loanword
        }
        return nonZero + remaining
    }

    public func count(for category: MistakeCategory) -> Int {
        categoryCounts.first { $0.category == category }?.count ?? 0
    }
}

public enum InsightsCalculator {
    public static func stats(
        corrections: [AcceptedCorrection],
        range: InsightRange,
        language: ProofreadingLanguage? = nil,
        now: Date,
        calendar: Calendar = .current
    ) -> InsightStats {
        stats(
            corrections: corrections,
            activity: [],
            range: range,
            language: language,
            now: now,
            calendar: calendar
        )
    }

    public static func stats(
        corrections: [AcceptedCorrection],
        activity: [ActivityEvent],
        range: InsightRange,
        language: ProofreadingLanguage? = nil,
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

        var sentencesChecked = 0
        var wordsChecked = 0
        var suggestionsDismissed = 0
        for event in activity {
            switch event.metric {
            case .sentencesChecked: sentencesChecked += event.count
            case .wordsChecked: wordsChecked += event.count
            case .suggestionsDismissed: suggestionsDismissed += event.count
            }
        }

        let recurring = recurringEdits(from: corrections)
        let (buckets, checkedBuckets) = makeBuckets(
            corrections: corrections,
            activity: activity,
            range: range,
            now: now,
            calendar: calendar
        )
        return InsightStats(
            totalAccepted: corrections.count,
            sentencesChecked: sentencesChecked,
            wordsChecked: wordsChecked,
            suggestionsDismissed: suggestionsDismissed,
            categoryCounts: categoryCounts,
            recurringEdits: recurring,
            buckets: buckets,
            checkedBuckets: checkedBuckets,
            language: language
        )
    }

    public static func recurringEdits(from corrections: [AcceptedCorrection]) -> [RecurringEdit] {
        struct Key: Hashable {
            let language: ProofreadingLanguage
            let original: String
            let suggestion: String
        }

        var groups: [Key: (count: Int, lastSeen: Date, category: MistakeCategory)] = [:]
        for correction in corrections {
            let key = Key(
                language: correction.language,
                original: correction.original,
                suggestion: correction.suggestion
            )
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
                    lastSeen: value.lastSeen,
                    language: key.language
                )
            }
            .sorted { lhs, rhs in
                if lhs.count != rhs.count { return lhs.count > rhs.count }
                if lhs.lastSeen != rhs.lastSeen { return lhs.lastSeen > rhs.lastSeen }
                if lhs.language != rhs.language { return lhs.language.rawValue < rhs.language.rawValue }
                if lhs.original != rhs.original { return lhs.original < rhs.original }
                return lhs.suggestion < rhs.suggestion
            }
    }

    private static func orderIndex(_ category: MistakeCategory) -> Int {
        MistakeCategory.allCases.firstIndex(of: category) ?? 0
    }

    private static func makeBuckets(
        corrections: [AcceptedCorrection],
        activity: [ActivityEvent],
        range: InsightRange,
        now: Date,
        calendar: Calendar
    ) -> (applied: [InsightBucket], checked: [InsightBucket]) {
        let starts: [Date]
        let bucketKey: (Date) -> Date?
        switch range {
        case .last7Days, .last30Days:
            let days = range.days ?? 7
            guard let first = range.windowStart(now: now, calendar: calendar) else {
                return ([], [])
            }
            starts = (0..<days).compactMap { calendar.date(byAdding: .day, value: $0, to: first) }
            bucketKey = { calendar.startOfDay(for: $0) }
        case .allTime:
            let currentComponents = calendar.dateComponents([.year, .month], from: now)
            guard let currentMonth = calendar.date(from: currentComponents) else {
                return ([], [])
            }
            var months: [Date] = []
            for offset in (0..<12).reversed() {
                if let month = calendar.date(byAdding: .month, value: -offset, to: currentMonth) {
                    months.append(month)
                }
            }
            starts = months
            bucketKey = { date in
                let components = calendar.dateComponents([.year, .month], from: date)
                return calendar.date(from: components)
            }
        }

        let allowed = Set(starts)
        var appliedCounts: [Date: Int] = [:]
        for correction in corrections {
            guard let key = bucketKey(correction.timestamp), allowed.contains(key) else { continue }
            appliedCounts[key, default: 0] += 1
        }
        var checkedCounts: [Date: Int] = [:]
        for event in activity where event.metric == .sentencesChecked {
            guard let key = bucketKey(event.timestamp), allowed.contains(key) else { continue }
            checkedCounts[key, default: 0] += event.count
        }

        var buckets = starts.map { InsightBucket(start: $0, count: appliedCounts[$0] ?? 0) }
        var checkedBuckets = starts.map { InsightBucket(start: $0, count: checkedCounts[$0] ?? 0) }
        if range == .allTime,
            buckets.allSatisfy({ $0.count == 0 }),
            checkedBuckets.allSatisfy({ $0.count == 0 }),
            let last = starts.last
        {
            buckets = [InsightBucket(start: last, count: 0)]
            checkedBuckets = [InsightBucket(start: last, count: 0)]
        }
        return (buckets, checkedBuckets)
    }
}
