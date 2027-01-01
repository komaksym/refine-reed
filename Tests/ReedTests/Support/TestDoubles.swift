import Foundation
import ReedCore

@MainActor
final class FakeTextSurface: TextEditingSurface {
    var snapshot: FieldSnapshot?
    var replaceSucceeds = true
    var replaced: [(text: String, selection: NSRange)] = []

    init(snapshot: FieldSnapshot? = nil) {
        self.snapshot = snapshot
    }

    func currentSnapshot() -> FieldSnapshot? {
        snapshot
    }

    @discardableResult
    func replaceText(with newText: String, selection: NSRange) -> Bool {
        guard replaceSucceeds, let snapshot else { return false }
        replaced.append((newText, selection))
        self.snapshot = snapshot.with(text: newText, selection: selection)
        return true
    }
}

final class StubSuggestionClient: SuggestionCompleting, @unchecked Sendable {
    typealias Handler = @Sendable (AppConfig, String, String, ProofreadingLanguage) async throws -> SuggestionPayload?
    private let handler: Handler

    init(handler: @escaping Handler) {
        self.handler = handler
    }

    init(handler: @escaping @Sendable (AppConfig, String, String) async throws -> SuggestionPayload?) {
        self.handler = { config, key, text, _ in
            try await handler(config, key, text)
        }
    }

    func suggest(
        config: AppConfig,
        apiKey: String,
        text: String,
        language: ProofreadingLanguage
    ) async throws -> SuggestionPayload? {
        try await handler(config, apiKey, text, language)
    }
}

final class RecordingSuggestionClient: SuggestionCompleting, @unchecked Sendable {
    private let lock = NSLock()
    private var _requests: [String] = []
    private let handler: (@Sendable (String) -> SuggestionPayload?)?

    init(handler: (@Sendable (String) -> SuggestionPayload?)? = nil) {
        self.handler = handler
    }

    var requests: [String] {
        lock.lock()
        defer { lock.unlock() }
        return _requests
    }

    private func record(_ text: String) {
        lock.lock()
        _requests.append(text)
        lock.unlock()
    }

    func suggest(
        config: AppConfig,
        apiKey: String,
        text: String,
        language: ProofreadingLanguage
    ) async throws -> SuggestionPayload? {
        record(text)
        return handler?(text)
    }
}

@MainActor
func waitUntil(
    timeout: TimeInterval = 2.0,
    _ condition: @MainActor () -> Bool
) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if condition() { return true }
        try? await Task.sleep(nanoseconds: 5_000_000)
    }
    return condition()
}

func fixedCalendar(timeZone: String = "Europe/Warsaw") -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: timeZone) ?? TimeZone(secondsFromGMT: 0)!
    calendar.locale = Locale(identifier: "pl_PL")
    return calendar
}

func makeDate(
    _ year: Int,
    _ month: Int,
    _ day: Int,
    _ hour: Int = 12,
    _ minute: Int = 0,
    timeZone: String = "Europe/Warsaw"
) -> Date {
    let calendar = fixedCalendar(timeZone: timeZone)
    var components = DateComponents()
    components.year = year
    components.month = month
    components.day = day
    components.hour = hour
    components.minute = minute
    components.second = 0
    return calendar.date(from: components)!
}
