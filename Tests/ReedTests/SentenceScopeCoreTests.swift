import Foundation
import ReedCore
import Testing

@testable import ReedCore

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

@Suite("Privacy exclusions and sentence minimization")
struct PrivacyAndReplacementSafetyTests {
    @Test("Polish password literals and confirm-password labels are sensitive")
    func polishSensitiveLiterals() {
        let metadata: [(placeholder: String?, title: String?, help: String?)] = [
            ("Hasło", nil, nil),
            ("hasła", nil, nil),
            ("Podaj hasło", nil, nil),
            ("Potwierdzenie hasła", nil, nil),
            ("Potwierdź hasło", nil, nil),
            ("Powtórz hasła", nil, nil),
            (nil, "POTWIERDZENIE HASŁA", nil),
            (nil, nil, "Wpisz hasło"),
            (nil, nil, "Potwierdzenie hasła"),
            ("Numer karty", nil, nil),
            ("Klucz API", nil, nil),
            ("Kod SMS", nil, nil),
        ]
        for item in metadata {
            #expect(
                ExclusionPolicy.isSensitive(
                    role: "AXTextField",
                    subrole: nil,
                    placeholder: item.placeholder,
                    title: item.title,
                    help: item.help
                ),
                "Expected sensitive metadata \(item)"
            )
            #expect(
                !ExclusionPolicy().allowsField(
                    bundleID: "com.apple.TextEdit",
                    role: "AXTextField",
                    subrole: nil,
                    placeholder: item.placeholder,
                    title: item.title,
                    help: item.help
                )
            )
        }
        #expect(
            ExclusionPolicy.isSensitive(
                role: "AXTextField",
                subrole: nil,
                description: "Potwierdzenie hasła"
            )
        )
        #expect(!ExclusionPolicy.isSensitive(role: "AXTextArea", subrole: nil, placeholder: "Napisz wiadomość"))
        #expect(!ExclusionPolicy.isSensitive(role: "AXTextField", subrole: nil, placeholder: "Wyszukaj"))
    }

    @Test("Sentence extraction keeps UTF-16 ranges and multiline sentences")
    func sentencesAndUTF16() {
        let text = "Pierwsze zdanie. Wczoraj poszłem do sklepu. Ostatnie zdanie."
        let second = (text as NSString).range(of: "Wczoraj poszłem do sklepu.")
        let excerpt = SentenceSegmenter.excerpt(
            in: text,
            around: NSRange(location: second.location + 4, length: 0)
        )
        #expect(excerpt.range == second)
        #expect(excerpt.text == "Wczoraj poszłem do sklepu.")

        let emoji = "😀 Wstęp. Drugie zdanie z 😀 w środku. Koniec."
        let secondEmoji = (emoji as NSString).range(of: "Drugie zdanie z 😀 w środku.")
        let emojiExcerpt = SentenceSegmenter.excerpt(
            in: emoji,
            around: NSRange(location: secondEmoji.location + (secondEmoji.length - 1), length: 0)
        )
        #expect(emojiExcerpt.range == secondEmoji)
        #expect(emojiExcerpt.text == "Drugie zdanie z 😀 w środku.")

        let multiline = "Wstęp. Wczoraj\nposzłem do sklepu. Koniec."
        let secondLine = (multiline as NSString).range(of: "Wczoraj\nposzłem do sklepu.")
        let multilineExcerpt = SentenceSegmenter.excerpt(
            in: multiline,
            around: NSRange(location: secondLine.location + 3, length: 0)
        )
        #expect(multilineExcerpt.range == secondLine)
        #expect(multilineExcerpt.text == "Wczoraj\nposzłem do sklepu.")

        let changed = SentenceSegmenter.changedRange(from: "Lubie kawe", to: "Lubie kawe i herbate")
        #expect(changed == NSRange(location: 10, length: 10))
    }
}

@Suite("Coordinator sentence minimizing and replacement")
@MainActor
struct CoordinatorSentenceSafetyTests {
    private func snapshot(
        _ text: String,
        selection: NSRange? = nil,
        fieldID: String = "field-1"
    ) -> FieldSnapshot {
        FieldSnapshot(
            fieldID: fieldID,
            appBundleID: "com.example.Writer",
            text: text,
            selection: selection ?? NSRange(location: text.utf16.count, length: 0)
        )
    }

    @Test("Request carries only the edited sentence and apply preserves surrounding text")
    func minimizedRequestAndApply() async throws {
        let original = "Pierwsze zdanie. Wczoraj poszłem do sklepu. Ostatnie zdanie."
        let sentence = (original as NSString).range(of: "Wczoraj poszłem do sklepu.")
        let selection = NSRange(location: sentence.location + sentence.length, length: 0)
        let surface = FakeTextSurface(snapshot: snapshot(original, selection: selection))
        let history = try HistoryStore(path: ":memory:")
        let client = RecordingSuggestionClient { text in
            if text == "Wczoraj poszłem do sklepu." {
                return SuggestionPayload(
                    suggestion: "Wczoraj poszedłem do sklepu.",
                    explanation: "Poprawiono formę.",
                    category: .inflection
                )
            }
            return nil
        }
        let coordinator = SuggestionCoordinator(
            client: client,
            configProvider: { .defaultConfig },
            apiKeyProvider: { "test-key-not-real" },
            surface: surface,
            history: history,
            now: { makeDate(2026, 12, 23, 12) },
            cleanDismissNanoseconds: 80_000_000
        )

        coordinator.fieldChanged(try #require(surface.currentSnapshot()))
        #expect(coordinator.phase == .idle)
        try await Task.sleep(nanoseconds: 40_000_000)
        #expect(client.requests.isEmpty)

        coordinator.triggerCheck()
        #expect(await waitUntil { coordinator.currentSuggestion != nil })
        #expect(client.requests == ["Wczoraj poszłem do sklepu."])
        let suggestion = try #require(coordinator.currentSuggestion)
        #expect(suggestion.original == "Wczoraj poszłem do sklepu.")
        #expect(suggestion.suggested == "Wczoraj poszedłem do sklepu.")
        #expect(suggestion.sentenceRange == sentence)
        #expect(suggestion.edits.count == 1)

        coordinator.acceptSuggestion()
        let expected = "Pierwsze zdanie. Wczoraj poszedłem do sklepu. Ostatnie zdanie."
        #expect(surface.replaced.count == 1)
        #expect(surface.snapshot?.text == expected)
        #expect(surface.snapshot?.text.hasPrefix("Pierwsze zdanie. ") == true)
        #expect(surface.snapshot?.text.hasSuffix(" Ostatnie zdanie.") == true)
        #expect(
            surface.snapshot?.selection
                == NSRange(location: sentence.location + "Wczoraj poszedłem do sklepu.".utf16.count, length: 0)
        )

        let records = try history.fetchCorrections()
        #expect(records.count == 1)
        #expect(records[0].original == "Wczoraj poszłem do sklepu.")
        #expect(records[0].suggestion == "Wczoraj poszedłem do sklepu.")
        #expect(records[0].edits.first?.originalRange == NSRange(location: 8, length: 7))

        coordinator.fieldChanged(try #require(surface.currentSnapshot()))
        try await Task.sleep(nanoseconds: 30_000_000)
        #expect(client.requests.count == 1)
        #expect(coordinator.phase == .idle)
    }

    @Test("Typing stays silent and the explicit on-demand check sends only the active sentence")
    func typingSilentAndOnDemandUsesActiveSentence() async throws {
        let first = "Pierwsze zdanie jest złe. Drugie zdanie."
        let firstRange = (first as NSString).range(of: "Pierwsze zdanie jest złe.")
        let surface = FakeTextSurface(
            snapshot: snapshot(first, selection: NSRange(location: firstRange.location + firstRange.length, length: 0))
        )
        let history = try HistoryStore(path: ":memory:")
        let client = RecordingSuggestionClient { text in
            SuggestionPayload(suggestion: text, explanation: "x", category: .style)
        }
        let coordinator = SuggestionCoordinator(
            client: client,
            configProvider: { .defaultConfig },
            apiKeyProvider: { "test-key-not-real" },
            surface: surface,
            history: history
        )

        coordinator.fieldChanged(try #require(surface.currentSnapshot()))
        let second = "Pierwsze zdanie jest złe. Drugie zdanie jest nowe."
        let secondRange = (second as NSString).range(of: "Drugie zdanie jest nowe.")
        surface.snapshot = snapshot(
            second,
            selection: NSRange(location: secondRange.location + secondRange.length, length: 0)
        )
        coordinator.fieldChanged(try #require(surface.currentSnapshot()))
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(client.requests.isEmpty)
        #expect(coordinator.phase == .idle)

        coordinator.triggerCheck()
        #expect(await waitUntil(timeout: 2) { !client.requests.isEmpty })
        #expect(client.requests == ["Drugie zdanie jest nowe."])
    }

    @Test("Unchanged text with caret motion never sends a request")
    func caretMotionDoesNotSchedule() async throws {
        let text = "Lubie kawe."
        let surface = FakeTextSurface(snapshot: snapshot(text))
        let history = try HistoryStore(path: ":memory:")
        let client = RecordingSuggestionClient { text in
            SuggestionPayload(suggestion: text, explanation: "x", category: .style)
        }
        let coordinator = SuggestionCoordinator(
            client: client,
            configProvider: { .defaultConfig },
            apiKeyProvider: { "test-key-not-real" },
            surface: surface,
            history: history
        )
        coordinator.fieldChanged(try #require(surface.currentSnapshot()))
        coordinator.selectionChanged(NSRange(location: 2, length: 0))
        coordinator.fieldChanged(snapshot(text, selection: NSRange(location: 2, length: 0)))
        try await Task.sleep(nanoseconds: 30_000_000)
        #expect(client.requests.isEmpty)
        #expect(coordinator.phase == .idle)
    }
}
