import Foundation
import Security
import Testing

@testable import ReedCore

private final class ControllableClient: SuggestionCompleting, @unchecked Sendable {
    private let lock = NSLock()
    private var continuations: [CheckedContinuation<SuggestionPayload?, Error>] = []
    private var queuedResults: [Result<SuggestionPayload?, Error>] = []
    private var _requests: [String] = []

    var requests: [String] {
        lock.lock()
        defer { lock.unlock() }
        return _requests
    }

    func suggest(
        config: AppConfig,
        apiKey: String,
        text: String,
        language: ProofreadingLanguage
    ) async throws -> SuggestionPayload? {
        try await withCheckedThrowingContinuation { continuation in
            lock.lock()
            _requests.append(text)
            if queuedResults.isEmpty {
                continuations.append(continuation)
                lock.unlock()
            } else {
                let result = queuedResults.removeFirst()
                lock.unlock()
                continuation.resume(with: result)
            }
        }
    }

    func completeNext(with result: Result<SuggestionPayload?, Error>) {
        lock.lock()
        if continuations.isEmpty {
            queuedResults.append(result)
            lock.unlock()
        } else {
            let continuation = continuations.removeFirst()
            lock.unlock()
            continuation.resume(with: result)
        }
    }
}

@Suite("Suggestion coordinator")
@MainActor
struct SuggestionCoordinatorTests {
    private func makeSnapshot(_ text: String, selection: NSRange? = nil, fieldID: String = "field-1") -> FieldSnapshot {
        FieldSnapshot(
            fieldID: fieldID,
            appBundleID: "com.example.Writer",
            text: text,
            selection: selection ?? NSRange(location: text.utf16.count, length: 0)
        )
    }

    private func makeCoordinator(
        client: any SuggestionCompleting,
        surface: FakeTextSurface,
        history: HistoryStore,
        key: String? = "test-key-not-real",
        config: AppConfig = .defaultConfig,
        now: @escaping () -> Date = { makeDate(2026, 12, 23, 12) },
        cleanDismiss: UInt64 = 60_000_000
    ) -> SuggestionCoordinator {
        SuggestionCoordinator(
            client: client,
            configProvider: { config },
            apiKeyProvider: { key },
            surface: surface,
            history: history,
            now: now,
            cleanDismissNanoseconds: cleanDismiss
        )
    }

    @Test("Typing alone never calls the client; on-demand check flows to selective apply and history")
    func fullFlowWithSelectiveApply() async throws {
        let surface = FakeTextSurface(snapshot: makeSnapshot("Lubie kawe"))
        let history = try HistoryStore(path: ":memory:")
        let client = StubSuggestionClient { _, _, text in
            #expect(text == "Lubie kawe")
            return SuggestionPayload(
                suggestion: "Lubię kawę",
                explanation: "Poprawiono diakrytyki.",
                category: .spelling
            )
        }
        let coordinator = makeCoordinator(client: client, surface: surface, history: history)
        var phases: [WatcherPhase] = []
        coordinator.onStateChange = { phases.append($0) }

        coordinator.fieldChanged(surface.currentSnapshot()!)
        #expect(coordinator.phase == .idle)
        #expect(coordinator.currentSuggestion == nil)

        coordinator.triggerCheck()
        #expect(coordinator.phase == .checking)
        #expect(coordinator.currentSuggestion == nil)

        let reachedSuggestion = await waitUntil { coordinator.phase.suggestion != nil }
        #expect(reachedSuggestion)
        guard let suggestion = coordinator.currentSuggestion else {
            Issue.record("Expected suggestion")
            return
        }
        #expect(suggestion.suggested == "Lubię kawę")
        #expect(suggestion.category == .spelling)
        #expect(coordinator.enabledEditIDs == [0, 1])
        #expect(coordinator.previewText == "Lubię kawę")
        #expect(coordinator.canApply)

        let checkedStats = try history.stats(range: .allTime)
        #expect(checkedStats.sentencesChecked == 1)
        #expect(checkedStats.wordsChecked == 2)
        #expect(checkedStats.suggestionsDismissed == 0)
        #expect(checkedStats.totalAccepted == 0)

        coordinator.toggleEdit(id: 1)
        #expect(coordinator.enabledEditIDs == [0])
        #expect(coordinator.previewText == "Lubię kawe")
        #expect(coordinator.previewEdits.count == 1)
        #expect(coordinator.previewSegments.contains(.removed("Lubie")))
        #expect(coordinator.previewSegments.contains(.inserted("Lubię")))

        coordinator.toggleEdit(id: 0)
        #expect(!coordinator.canApply)
        coordinator.toggleEdit(id: 0)
        #expect(coordinator.canApply)

        coordinator.acceptSuggestion()
        #expect(coordinator.phase == .idle)
        #expect(surface.replaced.count == 1)
        #expect(surface.snapshot?.text == "Lubię kawe")
        #expect(surface.snapshot?.selection == NSRange(location: 10, length: 0))

        let records = try history.fetchCorrections()
        #expect(records.count == 1)
        #expect(records[0].original == "Lubie kawe")
        #expect(records[0].suggestion == "Lubię kawe")
        #expect(records[0].category == .spelling)
        #expect(records[0].edits.map(\.id) == [0])
        #expect(records[0].appBundleID == "com.example.Writer")
        #expect(records[0].timestamp == makeDate(2026, 12, 23, 12))
        let appliedStats = try history.stats(range: .allTime)
        #expect(appliedStats.totalAccepted == 1)
        #expect(appliedStats.sentencesChecked == 1)
        #expect(appliedStats.wordsChecked == 2)
        #expect(appliedStats.suggestionsDismissed == 0)

        #expect(!phases.contains(.idle) || phases.contains(.checking))
        #expect(phases.contains(.checking))
        #expect(phases.contains { $0.suggestion != nil })
        #expect(phases.last == .idle)

        // Echo after the AX replacement must not trigger another check.
        coordinator.fieldChanged(surface.currentSnapshot()!)
        try await Task.sleep(nanoseconds: 30_000_000)
        #expect(coordinator.phase == .idle)
        #expect(try history.fetchCorrections().count == 1)
    }

    @Test("Trigger toggles off active checking, suggesting, clean and error states")
    func triggerTogglesOff() async throws {
        let surface = FakeTextSurface(snapshot: makeSnapshot("Lubie kawe"))
        let history = try HistoryStore(path: ":memory:")
        let client = ControllableClient()
        let coordinator = makeCoordinator(client: client, surface: surface, history: history)

        coordinator.triggerCheck()
        #expect(coordinator.phase == .checking)
        #expect(await waitUntil { client.requests.count == 1 })
        coordinator.triggerCheck()
        #expect(coordinator.phase == .idle)
        client.completeNext(
            with: .success(SuggestionPayload(suggestion: "Lubię kawę", explanation: "x", category: .spelling))
        )
        try await Task.sleep(nanoseconds: 30_000_000)
        #expect(coordinator.phase == .idle)
        #expect(coordinator.currentSuggestion == nil)

        let dictating = ControllableClient()
        dictating.completeNext(
            with: .success(SuggestionPayload(suggestion: "Lubię kawę", explanation: "x", category: .spelling))
        )
        let second = makeCoordinator(client: dictating, surface: surface, history: history)
        second.triggerCheck()
        #expect(await waitUntil { second.phase.suggestion != nil })
        second.triggerCheck()
        #expect(second.phase == .idle)
        #expect(surface.replaced.isEmpty)

        let cleanSurface = FakeTextSurface(snapshot: makeSnapshot("To jest poprawne zdanie."))
        let cleanClient = StubSuggestionClient { _, _, _ in nil }
        let cleanCoordinator = makeCoordinator(
            client: cleanClient,
            surface: cleanSurface,
            history: history,
            cleanDismiss: 5_000_000_000
        )
        cleanCoordinator.triggerCheck()
        #expect(await waitUntil { cleanCoordinator.phase == .clean })
        cleanCoordinator.triggerCheck()
        #expect(cleanCoordinator.phase == .idle)

        let errorClient = StubSuggestionClient { _, _, _ in
            throw WatcherError.http(status: 401, message: "Invalid key")
        }
        let errorCoordinator = makeCoordinator(client: errorClient, surface: surface, history: history)
        errorCoordinator.triggerCheck()
        #expect(await waitUntil { errorCoordinator.phase.error != nil })
        errorCoordinator.triggerCheck()
        #expect(errorCoordinator.phase == .idle)
    }

    @Test("Unchanged reply shows clean state and auto-dismisses; typing cancels it immediately")
    func cleanStateAutoDismissesAndTypingCancels() async throws {
        let surface = FakeTextSurface(snapshot: makeSnapshot("To jest poprawne zdanie."))
        let history = try HistoryStore(path: ":memory:")
        let client = StubSuggestionClient { _, _, _ in nil }
        let coordinator = makeCoordinator(
            client: client,
            surface: surface,
            history: history,
            cleanDismiss: 80_000_000
        )

        coordinator.triggerCheck()
        #expect(coordinator.phase == .checking)
        #expect(await waitUntil { coordinator.phase == .clean })
        #expect(await waitUntil(timeout: 1.0) { coordinator.phase == .idle })

        let secondClient = StubSuggestionClient { _, _, _ in nil }
        let second = makeCoordinator(
            client: secondClient,
            surface: surface,
            history: history,
            cleanDismiss: 5_000_000_000
        )
        second.triggerCheck()
        #expect(await waitUntil { second.phase == .clean })
        second.fieldChanged(surface.snapshot!.with(text: "To jest poprawne zdanie. Dalej"))
        #expect(second.phase == .idle)
        try await Task.sleep(nanoseconds: 60_000_000)
        #expect(second.phase == .idle)
    }

    @Test("Stale reply is dropped after newer typing and fresh reply wins")
    func staleReplyRejected() async throws {
        let surface = FakeTextSurface(snapshot: makeSnapshot("Lubie kawe"))
        let history = try HistoryStore(path: ":memory:")
        let client = ControllableClient()
        let coordinator = makeCoordinator(client: client, surface: surface, history: history)

        let first = surface.currentSnapshot()!
        coordinator.fieldChanged(first)
        coordinator.triggerCheck()
        #expect(await waitUntil { client.requests.count == 1 })
        #expect(coordinator.phase == .checking)

        let secondText = "Lubie kawe i herbate"
        surface.snapshot = surface.snapshot?.with(
            text: secondText,
            selection: NSRange(location: secondText.utf16.count, length: 0)
        )
        let second = surface.currentSnapshot()!
        coordinator.fieldChanged(second)
        #expect(coordinator.phase == .idle)
        #expect(coordinator.machine.revision == 3)

        client.completeNext(
            with: .success(SuggestionPayload(suggestion: "Lubię kawę", explanation: "stale", category: .spelling))
        )
        try await Task.sleep(nanoseconds: 40_000_000)
        #expect(coordinator.phase == .idle)
        #expect(coordinator.currentSuggestion == nil)
        let staleStats = try history.stats(range: .allTime)
        #expect(staleStats.sentencesChecked == 0)
        #expect(staleStats.wordsChecked == 0)

        coordinator.triggerCheck()
        #expect(await waitUntil { client.requests.count == 2 })
        #expect(coordinator.phase == .checking)
        client.completeNext(
            with: .success(
                SuggestionPayload(suggestion: "Lubię kawę i herbatę", explanation: "fresh", category: .spelling)
            )
        )
        #expect(await waitUntil { coordinator.phase.suggestion != nil })
        #expect(coordinator.currentSuggestion?.original == secondText)
        #expect(coordinator.currentSuggestion?.suggested == "Lubię kawę i herbatę")
        #expect(try history.fetchCorrections().isEmpty)
        let freshStats = try history.stats(range: .allTime)
        #expect(freshStats.sentencesChecked == 1)
        #expect(freshStats.wordsChecked == 4)
    }

    @Test("Selection change while checking rejects the reply and never applies")
    func selectionChangeRejectsReply() async throws {
        let surface = FakeTextSurface(snapshot: makeSnapshot("Lubie kawe"))
        let history = try HistoryStore(path: ":memory:")
        let client = ControllableClient()
        let coordinator = makeCoordinator(client: client, surface: surface, history: history)

        coordinator.fieldChanged(surface.currentSnapshot()!)
        coordinator.triggerCheck()
        #expect(await waitUntil { client.requests.count == 1 })
        #expect(coordinator.phase == .checking)

        coordinator.selectionChanged(NSRange(location: 2, length: 0))
        #expect(coordinator.phase == .idle)

        client.completeNext(
            with: .success(SuggestionPayload(suggestion: "Lubię kawę", explanation: "x", category: .spelling))
        )
        try await Task.sleep(nanoseconds: 40_000_000)
        #expect(coordinator.phase == .idle)
        #expect(coordinator.currentSuggestion == nil)
        #expect(surface.replaced.isEmpty)
        #expect(try history.fetchCorrections().isEmpty)
    }

    @Test("Changed selection before apply is rejected without touching the field")
    func changedSelectionBeforeApplyRejected() async throws {
        let surface = FakeTextSurface(snapshot: makeSnapshot("Lubie kawe"))
        let history = try HistoryStore(path: ":memory:")
        let client = StubSuggestionClient { _, _, _ in
            SuggestionPayload(suggestion: "Lubię kawę", explanation: "x", category: .spelling)
        }
        let coordinator = makeCoordinator(client: client, surface: surface, history: history)
        coordinator.fieldChanged(surface.currentSnapshot()!)
        coordinator.triggerCheck()
        #expect(await waitUntil { coordinator.phase.suggestion != nil })

        surface.snapshot = surface.snapshot?.with(selection: NSRange(location: 1, length: 0))
        coordinator.acceptSuggestion()
        #expect(coordinator.phase == .idle)
        #expect(surface.replaced.isEmpty)
        #expect(surface.snapshot?.text == "Lubie kawe")
        #expect(try history.fetchCorrections().isEmpty)
    }

    @Test("Changed field before apply is rejected even with identical text")
    func changedFieldBeforeApplyRejected() async throws {
        let surface = FakeTextSurface(snapshot: makeSnapshot("Lubie kawe", fieldID: "field-1"))
        let history = try HistoryStore(path: ":memory:")
        let client = StubSuggestionClient { _, _, _ in
            SuggestionPayload(suggestion: "Lubię kawę", explanation: "x", category: .spelling)
        }
        let coordinator = makeCoordinator(client: client, surface: surface, history: history)
        coordinator.fieldChanged(surface.currentSnapshot()!)
        coordinator.triggerCheck()
        #expect(await waitUntil { coordinator.phase.suggestion != nil })

        surface.snapshot = surface.snapshot?.with().withFieldID("field-2")
        coordinator.acceptSuggestion()
        #expect(coordinator.phase == .idle)
        #expect(surface.replaced.isEmpty)
        #expect(try history.fetchCorrections().isEmpty)
    }

    @Test("Missing API key surfaces error without calling the client")
    func missingKeyError() async throws {
        let surface = FakeTextSurface(snapshot: makeSnapshot("Lubie kawe"))
        let history = try HistoryStore(path: ":memory:")
        let client = ControllableClient()
        let coordinator = makeCoordinator(client: client, surface: surface, history: history, key: nil)

        coordinator.fieldChanged(surface.currentSnapshot()!)
        coordinator.triggerCheck()
        #expect(await waitUntil { coordinator.phase.error == .missingAPIKey })
        #expect(client.requests.isEmpty)
    }

    @Test("Storage read errors surface distinctly instead of looking like a missing key")
    func storageReadFailureError() async throws {
        let surface = FakeTextSurface(snapshot: makeSnapshot("Lubie kawe"))
        let history = try HistoryStore(path: ":memory:")
        let client = ControllableClient()
        let secretError = SecretStoreError.read(errSecInteractionNotAllowed)
        let coordinator = SuggestionCoordinator(
            client: client,
            configProvider: { .defaultConfig },
            apiKeyProvider: { throw secretError },
            surface: surface,
            history: history,
            cleanDismissNanoseconds: 60_000_000
        )

        coordinator.fieldChanged(surface.currentSnapshot()!)
        coordinator.triggerCheck()
        #expect(await waitUntil { coordinator.phase.error == .keychain(secretError.message) })
        #expect(coordinator.phase.error != .missingAPIKey)
        #expect(client.requests.isEmpty)
    }

    @Test("Client errors surface typed error and retry re-checks the same field")
    func errorAndRetry() async throws {
        let surface = FakeTextSurface(snapshot: makeSnapshot("Lubie kawe"))
        let history = try HistoryStore(path: ":memory:")
        let counter = LockedCounter()
        let client = StubSuggestionClient { _, _, _ in
            if counter.increment() == 1 {
                throw WatcherError.http(status: 401, message: "Invalid key")
            }
            return SuggestionPayload(suggestion: "Lubię kawę", explanation: "x", category: .spelling)
        }
        let coordinator = makeCoordinator(client: client, surface: surface, history: history)
        coordinator.fieldChanged(surface.currentSnapshot()!)
        coordinator.triggerCheck()
        #expect(await waitUntil { coordinator.phase.error == .http(status: 401, message: "Invalid key") })
        let failedStats = try history.stats(range: .allTime)
        #expect(failedStats.sentencesChecked == 0)
        #expect(failedStats.wordsChecked == 0)

        coordinator.retryLastCheck()
        #expect(await waitUntil { coordinator.phase.suggestion != nil })
        #expect(coordinator.currentSuggestion?.suggested == "Lubię kawę")
        let retriedStats = try history.stats(range: .allTime)
        #expect(retriedStats.sentencesChecked == 1)
        #expect(retriedStats.wordsChecked == 2)
    }

    @Test("Apply failure surfaces error and stores no history")
    func applyFailureRollsBack() async throws {
        let surface = FakeTextSurface(snapshot: makeSnapshot("Lubie kawe"))
        surface.replaceSucceeds = false
        let history = try HistoryStore(path: ":memory:")
        let client = StubSuggestionClient { _, _, _ in
            SuggestionPayload(suggestion: "Lubię kawę", explanation: "x", category: .spelling)
        }
        let coordinator = makeCoordinator(client: client, surface: surface, history: history)
        coordinator.fieldChanged(surface.currentSnapshot()!)
        coordinator.triggerCheck()
        #expect(await waitUntil { coordinator.phase.suggestion != nil })

        coordinator.acceptSuggestion()
        #expect(coordinator.phase == .error(.applyFailed))
        #expect(surface.snapshot?.text == "Lubie kawe")
        #expect(try history.fetchCorrections().isEmpty)
    }

    @Test("Suppressed texts show a notice with zero requests; disabled languages respect the mode")
    func gatePreventsRequests() async throws {
        let surface = FakeTextSurface(snapshot: makeSnapshot("Hi"))
        let history = try HistoryStore(path: ":memory:")
        let client = ControllableClient()
        let coordinator = makeCoordinator(client: client, surface: surface, history: history)

        let suppressed: [(String, SuppressionReason)] = [
            ("Hi", .tooShort),
            ("Це українське речення.", .pureUkrainian),
            ("let value = 42", .code),
        ]
        for (text, reason) in suppressed {
            surface.snapshot = makeSnapshot(text)
            coordinator.fieldChanged(surface.currentSnapshot()!)
            coordinator.triggerCheck()
            #expect(coordinator.phase == .notice(reason), "Should show notice for \(text)")
            #expect(coordinator.lastSuppression == reason, "Expected \(reason) for \(text)")
        }
        surface.snapshot = makeSnapshot("")
        coordinator.fieldChanged(surface.currentSnapshot()!)
        coordinator.triggerCheck()
        #expect(coordinator.phase == .notice(.empty))
        #expect(coordinator.lastSuppression == .empty)
        try await Task.sleep(nanoseconds: 30_000_000)
        #expect(client.requests.isEmpty)

        let polishOnly = makeCoordinator(
            client: client,
            surface: surface,
            history: history,
            config: AppConfig(languageMode: .polishOnly)
        )
        surface.snapshot = makeSnapshot("This is English text.")
        polishOnly.fieldChanged(surface.currentSnapshot()!)
        polishOnly.triggerCheck()
        #expect(polishOnly.phase == .notice(.languageDisabled))
        #expect(polishOnly.lastSuppression == .languageDisabled)
        #expect(client.requests.isEmpty)

        let englishOnly = makeCoordinator(
            client: client,
            surface: surface,
            history: history,
            config: AppConfig(languageMode: .englishOnly)
        )
        surface.snapshot = makeSnapshot("Lubie kawe.")
        englishOnly.fieldChanged(surface.currentSnapshot()!)
        englishOnly.triggerCheck()
        #expect(englishOnly.phase == .notice(.languageDisabled))
        #expect(englishOnly.lastSuppression == .languageDisabled)
        #expect(client.requests.isEmpty)
    }

    @Test("Suppression notice auto-dismisses, supports Esc dismiss, and never calls the client")
    func suppressionNoticeDismissesCleanly() async throws {
        let surface = FakeTextSurface(snapshot: makeSnapshot("Hi"))
        let history = try HistoryStore(path: ":memory:")
        let client = ControllableClient()
        let coordinator = makeCoordinator(
            client: client,
            surface: surface,
            history: history,
            cleanDismiss: 80_000_000
        )

        coordinator.fieldChanged(surface.currentSnapshot()!)
        coordinator.triggerCheck()
        #expect(coordinator.phase == .notice(.tooShort))
        #expect(await waitUntil(timeout: 5.0) { coordinator.phase == .idle })
        #expect(client.requests.isEmpty)

        coordinator.triggerCheck()
        #expect(coordinator.phase == .notice(.tooShort))
        coordinator.dismiss()
        #expect(coordinator.phase == .idle)
        #expect(client.requests.isEmpty)
    }

    @Test("Short dictated English sentence reaches the checker on demand")
    func shortEnglishSentenceReachesChecker() async throws {
        let original = "Can you hear me?"
        let surface = FakeTextSurface(snapshot: makeSnapshot(original))
        let history = try HistoryStore(path: ":memory:")
        let client = ControllableClient()
        let coordinator = makeCoordinator(client: client, surface: surface, history: history)
        coordinator.fieldChanged(surface.currentSnapshot()!)
        coordinator.triggerCheck()
        #expect(await waitUntil { client.requests == [original] })
        client.completeNext(with: .success(nil))
        #expect(await waitUntil { coordinator.phase == .clean })
        #expect(try history.stats(range: .allTime).sentencesChecked == 1)
    }

    @Test("English sentence flows through coordinator with English language routing and history")
    func englishFullFlow() async throws {
        let original = "She depend from her team."
        let surface = FakeTextSurface(snapshot: makeSnapshot(original))
        let history = try HistoryStore(path: ":memory:")
        let client = StubSuggestionClient { _, _, text, language in
            #expect(text == original)
            #expect(language == .english)
            return SuggestionPayload(
                suggestion: "She depends on her team.",
                explanation: "Fixed verb agreement and preposition.",
                category: .inflection
            )
        }
        let coordinator = makeCoordinator(client: client, surface: surface, history: history)
        coordinator.fieldChanged(surface.currentSnapshot()!)
        coordinator.triggerCheck()
        #expect(await waitUntil { coordinator.phase.suggestion != nil })
        #expect(coordinator.currentSuggestion?.language == .english)
        coordinator.acceptSuggestion()
        #expect(surface.snapshot?.text == "She depends on her team.")
        let records = try history.fetchCorrections(language: .english)
        #expect(records.count == 1)
        #expect(records[0].language == .english)
        #expect(try history.fetchCorrections(language: .polish).isEmpty)
    }

    @Test("Dismiss clears suggestion without applying")
    func dismissClears() async throws {
        let surface = FakeTextSurface(snapshot: makeSnapshot("Lubie kawe"))
        let history = try HistoryStore(path: ":memory:")
        let client = StubSuggestionClient { _, _, _ in
            SuggestionPayload(suggestion: "Lubię kawę", explanation: "x", category: .spelling)
        }
        let coordinator = makeCoordinator(client: client, surface: surface, history: history)
        coordinator.fieldChanged(surface.currentSnapshot()!)
        coordinator.triggerCheck()
        #expect(await waitUntil { coordinator.phase.suggestion != nil })
        coordinator.dismiss()
        #expect(coordinator.phase == .idle)
        #expect(surface.replaced.isEmpty)
        #expect(try history.fetchCorrections().isEmpty)
        let stats = try history.stats(range: .allTime)
        #expect(stats.sentencesChecked == 1)
        #expect(stats.wordsChecked == 2)
        #expect(stats.suggestionsDismissed == 1)
        #expect(stats.totalAccepted == 0)
    }
}

private final class LockedCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    func increment() -> Int {
        lock.lock()
        defer { lock.unlock() }
        value += 1
        return value
    }
}

extension FieldSnapshot {
    fileprivate func withFieldID(_ id: String) -> FieldSnapshot {
        FieldSnapshot(
            fieldID: id,
            appBundleID: appBundleID,
            text: text,
            selection: selection,
            fieldFrame: fieldFrame,
            caretRect: caretRect
        )
    }
}
