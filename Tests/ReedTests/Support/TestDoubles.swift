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

final class InMemoryConfigStore: ConfigStore {
    var config: AppConfig
    private(set) var hasSavedConfig: Bool
    private(set) var saveCount = 0

    init(config: AppConfig = .defaultConfig, hasSavedConfig: Bool = true) {
        self.config = config
        self.hasSavedConfig = hasSavedConfig
    }

    func load() -> AppConfig { config }

    func save(_ config: AppConfig) {
        self.config = config
        hasSavedConfig = true
        saveCount += 1
    }
}

final class InMemorySecretStore: SecretStore {
    private let lock = NSLock()
    private var key: String?
    var readError: Error?
    var writeError: Error?
    var deleteError: Error?

    init(key: String? = nil) {
        self.key = key
    }

    func readAPIKey() throws -> String? {
        lock.lock()
        defer { lock.unlock() }
        if let readError { throw readError }
        return key
    }

    func writeAPIKey(_ key: String) throws {
        lock.lock()
        defer { lock.unlock() }
        if let writeError { throw writeError }
        self.key = key
    }

    func deleteAPIKey() throws {
        lock.lock()
        defer { lock.unlock() }
        if let deleteError { throw deleteError }
        key = nil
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

func waitUntilAsync(
    timeout: TimeInterval = 2.0,
    _ condition: @Sendable () async -> Bool
) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if await condition() { return true }
        try? await Task.sleep(nanoseconds: 5_000_000)
    }
    return await condition()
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
