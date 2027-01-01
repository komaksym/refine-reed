import Foundation
import Testing

@testable import ReedCore

@Suite("Suggestion coordinator")
@MainActor
struct SuggestionCoordinatorTests {
    private func makeSnapshot(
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

    private func makeCoordinator(
        client: any SuggestionCompleting,
        surface: FakeTextSurface,
        history: HistoryStore,
        apiKeyProvider: @escaping () throws -> String? = { "test-key-not-real" }
    ) -> SuggestionCoordinator {
        SuggestionCoordinator(
            client: client,
            configProvider: { .defaultConfig },
            apiKeyProvider: apiKeyProvider,
            surface: surface,
            history: history,
            now: { makeDate(2026, 12, 23, 12) },
            cleanDismissNanoseconds: 60_000_000
        )
    }

    @Test("Missing or unreadable API key surfaces an error before any client request")
    func keyErrorsDoNotCallClient() async throws {
        let surface = FakeTextSurface(snapshot: makeSnapshot("Lubie kawe"))
        let history = try HistoryStore(path: ":memory:")
        let client = RecordingSuggestionClient()

        let missing = makeCoordinator(
            client: client,
            surface: surface,
            history: history,
            apiKeyProvider: { nil }
        )
        missing.fieldChanged(try #require(surface.currentSnapshot()))
        missing.triggerCheck()
        #expect(await waitUntil { missing.phase == .error(.missingAPIKey) })
        #expect(client.requests.isEmpty)

        let unreadable = makeCoordinator(
            client: client,
            surface: surface,
            history: history,
            apiKeyProvider: { throw SecretStoreError.storageRead }
        )
        unreadable.fieldChanged(try #require(surface.currentSnapshot()))
        unreadable.triggerCheck()
        #expect(
            await waitUntil {
                unreadable.phase == .error(.secretStorage(SecretStoreError.storageRead.message))
            }
        )
        #expect(unreadable.phase != .error(.missingAPIKey))
        #expect(client.requests.isEmpty)
    }

    @Test("Formatting guard preserves CRLF, indentation, and line-end word inserts")
    func formattingPreservedThroughCoordinator() async throws {
        let cases: [(original: String, suggestion: String, expected: String)] = [
            (
                "  line one\r\n\r\n    line two\r\n",
                "Line one.\nLine two.",
                "  Line one.\r\n\r\n    Line two.\r\n"
            ),
            (
                "I went\nhome.\n\nNext paragraph.",
                "I went to\nhome.\nNext paragraph.",
                "I went to\nhome.\n\nNext paragraph."
            ),
        ]
        for item in cases {
            let surface = FakeTextSurface(snapshot: makeSnapshot(item.original))
            let history = try HistoryStore(path: ":memory:")
            let client = RecordingSuggestionClient { _ in
                SuggestionPayload(suggestion: item.suggestion, explanation: "Fixed.", category: .syntax)
            }
            let coordinator = makeCoordinator(client: client, surface: surface, history: history)
            let snapshot = try #require(surface.currentSnapshot())
            let fullRange = NSRange(location: 0, length: (item.original as NSString).length)
            coordinator.fieldChanged(snapshot)
            coordinator.dispatch(.checkRequested(snapshot.withSentenceRange(fullRange)))
            #expect(await waitUntil { coordinator.phase.suggestion != nil })
            #expect(coordinator.currentSuggestion?.suggested == item.expected)
            coordinator.acceptSuggestion()
            #expect(surface.snapshot?.text == item.expected)
        }
    }

    @Test("Apply fails closed on changed context or replacement failure without storing history")
    func applySafety() async throws {
        let client = RecordingSuggestionClient { _ in
            SuggestionPayload(suggestion: "Lubię kawę", explanation: "x", category: .spelling)
        }

        let changedSelectionSurface = FakeTextSurface(snapshot: makeSnapshot("Lubie kawe"))
        let changedSelectionHistory = try HistoryStore(path: ":memory:")
        let changedSelection = makeCoordinator(
            client: client,
            surface: changedSelectionSurface,
            history: changedSelectionHistory
        )
        changedSelection.fieldChanged(try #require(changedSelectionSurface.currentSnapshot()))
        changedSelection.triggerCheck()
        #expect(await waitUntil { changedSelection.phase.suggestion != nil })
        changedSelectionSurface.snapshot = changedSelectionSurface.snapshot?.with(
            selection: NSRange(location: 1, length: 0)
        )
        changedSelection.acceptSuggestion()
        #expect(changedSelection.phase == .idle)
        #expect(changedSelectionSurface.replaced.isEmpty)
        #expect(try changedSelectionHistory.fetchCorrections().isEmpty)

        let changedFieldSurface = FakeTextSurface(snapshot: makeSnapshot("Lubie kawe", fieldID: "field-1"))
        let changedFieldHistory = try HistoryStore(path: ":memory:")
        let changedField = makeCoordinator(
            client: client,
            surface: changedFieldSurface,
            history: changedFieldHistory
        )
        changedField.fieldChanged(try #require(changedFieldSurface.currentSnapshot()))
        changedField.triggerCheck()
        #expect(await waitUntil { changedField.phase.suggestion != nil })
        changedFieldSurface.snapshot = makeSnapshot("Lubie kawe", fieldID: "field-2")
        changedField.acceptSuggestion()
        #expect(changedField.phase == .idle)
        #expect(changedFieldSurface.replaced.isEmpty)
        #expect(try changedFieldHistory.fetchCorrections().isEmpty)

        let failedSurface = FakeTextSurface(snapshot: makeSnapshot("Lubie kawe"))
        failedSurface.replaceSucceeds = false
        let failedHistory = try HistoryStore(path: ":memory:")
        let failed = makeCoordinator(client: client, surface: failedSurface, history: failedHistory)
        failed.fieldChanged(try #require(failedSurface.currentSnapshot()))
        failed.triggerCheck()
        #expect(await waitUntil { failed.phase.suggestion != nil })
        failed.acceptSuggestion()
        #expect(failed.phase == .error(.applyFailed))
        #expect(failedSurface.snapshot?.text == "Lubie kawe")
        #expect(try failedHistory.fetchCorrections().isEmpty)
    }
}
