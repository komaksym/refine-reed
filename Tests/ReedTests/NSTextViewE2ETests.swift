import AppKit
import Foundation
import ReedCore
import Testing

@testable import ReedKit

private func suggestionJSON(_ suggestion: String, _ explanation: String, _ category: String) -> String {
    let object: [String: String] = [
        "suggestion": suggestion,
        "explanation": explanation,
        "category": category,
    ]
    let data = (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
    return String(data: data, encoding: .utf8) ?? "{}"
}

private func requestUserText(_ request: MockHTTPRequest) -> String {
    let messages = request.jsonBody["messages"] as? [[String: Any]] ?? []
    return messages.last?["content"] as? String ?? ""
}

@Suite("NSTextView native E2E", .serialized)
@MainActor
struct NSTextViewE2ETests {
    private func makeTextView(_ text: String) -> (NSWindow, NSTextView) {
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 480, height: 140))
        textView.allowsUndo = true
        textView.isEditable = true
        textView.isSelectable = true
        textView.isRichText = false
        textView.font = NSFont.systemFont(ofSize: 15)
        textView.string = text
        textView.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        let window = NSWindow(
            contentRect: NSRect(x: -20_000, y: -20_000, width: 480, height: 140),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = textView
        window.layoutIfNeeded()
        return (window, textView)
    }

    private func makeCoordinator(
        server: MockOpenRouterServer,
        surface: NSTextViewSurface,
        history: HistoryStore,
        languageMode: ProofreadingLanguageMode = .auto
    ) -> SuggestionCoordinator {
        let client = OpenRouterClient(
            transport: makeTestTransport(timeout: 4),
            endpoint: server.baseURL.appendingPathComponent("api/v1/chat/completions")
        )
        let config = AppConfig(modelID: "google/gemma-4-26b-a4b-it", languageMode: languageMode)
        return SuggestionCoordinator(
            client: client,
            configProvider: { config },
            apiKeyProvider: { "fixture-key-not-real" },
            surface: surface,
            history: history,
            now: { makeDate(2026, 12, 23, 12) },
            cleanDismissNanoseconds: 80_000_000
        )
    }

    @Test("AX-style flow checks only on demand, applies selective NSTextView edits, stores history and ignores echo")
    func fullFlowWithSelectiveEdits() async throws {
        let server = MockOpenRouterServer { request in
            let user = requestUserText(request)
            if user.contains("Wczoraj poszłem do sklepu i kupilem kawe.") {
                return .chatCompletion(
                    content: suggestionJSON(
                        "Wczoraj poszedłem do sklepu i kupiłem kawę.",
                        "Poprawiono formy czasowników oraz diakrytyki.",
                        "inflection"
                    )
                )
            }
            if user.contains("Poszłem do domu.") {
                return .chatCompletion(
                    content: suggestionJSON("Poszedłem do domu.", "Poprawiono formę czasu przeszłego.", "inflection")
                )
            }
            return .chatCompletion(content: suggestionJSON(user, "Bez zmian.", "style"))
        }
        try await server.start()
        defer { server.stop() }

        let original = "Wczoraj poszłem do sklepu i kupilem kawe."
        let (window, textView) = makeTextView(original)
        defer { window.close() }
        let surface = NSTextViewSurface(
            textView: textView,
            fieldFrame: CGRect(x: 80, y: 220, width: 520, height: 120),
            caretRect: CGRect(x: 420, y: 280, width: 2, height: 18)
        )
        let history = try HistoryStore(path: ":memory:")
        let coordinator = makeCoordinator(server: server, surface: surface, history: history)

        var phases: [WatcherPhase] = []
        coordinator.onStateChange = { phases.append($0) }

        coordinator.fieldChanged(try #require(surface.currentSnapshot()))
        #expect(coordinator.phase == .idle)
        try await Task.sleep(nanoseconds: 80_000_000)
        #expect(server.requests.isEmpty)

        coordinator.triggerCheck()
        #expect(coordinator.phase == .checking)

        #expect(await waitUntil(timeout: 3) { coordinator.phase.suggestion != nil })
        guard let suggestion = coordinator.currentSuggestion else {
            Issue.record("Expected suggestion in NSTextView flow")
            return
        }
        #expect(suggestion.original == original)
        #expect(suggestion.suggested == "Wczoraj poszedłem do sklepu i kupiłem kawę.")
        #expect(suggestion.category == .inflection)
        #expect(suggestion.edits.count == 3)
        #expect(coordinator.enabledEditIDs == [0, 1, 2])
        #expect(coordinator.previewText == suggestion.suggested)

        // Selectively skip the last edit (kawe -> kawę); Tab then applies only enabled hunks.
        coordinator.toggleEdit(id: 2)
        #expect(coordinator.enabledEditIDs == [0, 1])
        let preview = "Wczoraj poszedłem do sklepu i kupiłem kawe."
        #expect(coordinator.previewText == preview)

        coordinator.acceptSuggestion()
        #expect(coordinator.phase == .idle)
        #expect(textView.string == preview)
        #expect(textView.selectedRange() == NSRange(location: preview.utf16.count, length: 0))
        #expect(textView.undoManager?.canUndo == true)

        #expect(phases.contains(.checking))
        #expect(phases.contains { $0.suggestion != nil })
        #expect(phases.last == .idle)

        // Verify the real HTTP request that reached the mock OpenRouter server.
        #expect(server.requests.count == 1)
        let request = try #require(server.requests.first)
        #expect(request.method == "POST")
        #expect(request.path == "/api/v1/chat/completions")
        #expect(request.header("authorization") == "Bearer fixture-key-not-real")
        #expect(request.jsonBody["model"] as? String == "google/gemma-4-26b-a4b-it")
        let user = requestUserText(request)
        #expect(user.contains(original))
        let messages = try #require(request.jsonBody["messages"] as? [[String: Any]])
        let system = try #require(messages.first?["content"] as? String)
        #expect(system.contains("neutral Polish"))
        #expect(system.contains("Do NOT translate foreign words into Polish"))
        #expect(system.contains("strictly in English"))

        // SQLite Correction History stores only what was actually applied.
        let records = try history.fetchCorrections(search: "poszlem")
        #expect(records.count == 1)
        #expect(records[0].original == original)
        #expect(records[0].suggestion == preview)
        #expect(records[0].category == .inflection)
        #expect(records[0].edits.map(\.id) == [0, 1])
        #expect(!records[0].suggestion.contains("kawę"))
        #expect(try history.fetchCorrections(search: "kupilem").count == 1)
        #expect(try history.fetchCorrections(search: "zupelnie inna fraza").isEmpty)

        // Echo notification after AX/NSTextView replacement must not call the model again.
        coordinator.fieldChanged(try #require(surface.currentSnapshot()))
        try await Task.sleep(nanoseconds: 80_000_000)
        #expect(coordinator.phase == .idle)
        #expect(server.requests.count == 1)
        #expect(try history.fetchCorrections().count == 1)

        // New typing stays silent until the next explicit on-demand check.
        let typed = preview + "\n\nPoszłem do domu."
        textView.string = typed
        textView.setSelectedRange(NSRange(location: (typed as NSString).length, length: 0))
        coordinator.fieldChanged(try #require(surface.currentSnapshot()))
        #expect(coordinator.phase == .idle)
        try await Task.sleep(nanoseconds: 80_000_000)
        #expect(server.requests.count == 1)

        coordinator.triggerCheck()
        #expect(await waitUntil(timeout: 3) { coordinator.phase.suggestion != nil })
        #expect(server.requests.count == 2)
        #expect(coordinator.currentSuggestion?.original == "Poszłem do domu.")
        #expect(coordinator.currentSuggestion?.suggested == "Poszedłem do domu.")
    }

    @Test("Esc dismisses the card, keeps NSTextView intact and records nothing")
    func escapeDismisses() async throws {
        let server = MockOpenRouterServer { request in
            let user = requestUserText(request)
            if user.contains("Lubie kawe.") {
                return .chatCompletion(
                    content: suggestionJSON("Lubię kawę.", "Poprawiono diakrytyki.", "spelling")
                )
            }
            return .chatCompletion(content: suggestionJSON(user, "Bez zmian.", "style"))
        }
        try await server.start()
        defer { server.stop() }

        let (window, textView) = makeTextView("Lubie kawe.")
        defer { window.close() }
        let surface = NSTextViewSurface(textView: textView)
        let history = try HistoryStore(path: ":memory:")
        let coordinator = makeCoordinator(server: server, surface: surface, history: history)

        coordinator.fieldChanged(try #require(surface.currentSnapshot()))
        #expect(coordinator.phase == .idle)
        coordinator.triggerCheck()
        #expect(await waitUntil(timeout: 3) { coordinator.phase.suggestion != nil })
        #expect(coordinator.currentSuggestion?.suggested == "Lubię kawę.")

        coordinator.dismiss()
        #expect(coordinator.phase == .idle)
        try await Task.sleep(nanoseconds: 60_000_000)
        #expect(textView.string == "Lubie kawe.")
        #expect(textView.selectedRange() == NSRange(location: 11, length: 0))
        #expect(server.requests.count == 1)
        #expect(try history.fetchCorrections().isEmpty)
    }

    @Test("Selection change during in-flight HTTP rejects the reply and leaves NSTextView untouched")
    func selectionChangeDuringHTTP() async throws {
        let server = MockOpenRouterServer { _ in
            Thread.sleep(forTimeInterval: 0.25)
            return .chatCompletion(
                content: suggestionJSON("Wczoraj poszedłem do sklepu.", "Poprawiono formę.", "inflection")
            )
        }
        try await server.start()
        defer { server.stop() }

        let original = "Wczoraj poszłem do sklepu."
        let (window, textView) = makeTextView(original)
        defer { window.close() }
        let surface = NSTextViewSurface(textView: textView)
        let history = try HistoryStore(path: ":memory:")
        let coordinator = makeCoordinator(server: server, surface: surface, history: history)

        coordinator.fieldChanged(try #require(surface.currentSnapshot()))
        coordinator.triggerCheck()
        #expect(await waitUntil(timeout: 2) { server.requests.count == 1 })
        #expect(coordinator.phase == .checking)

        textView.setSelectedRange(NSRange(location: 4, length: 0))
        coordinator.selectionChanged(textView.selectedRange())
        #expect(coordinator.phase == .idle)

        try await Task.sleep(nanoseconds: 380_000_000)
        #expect(coordinator.phase == .idle)
        #expect(coordinator.currentSuggestion == nil)
        #expect(textView.string == original)
        #expect(textView.selectedRange() == NSRange(location: 4, length: 0))
        #expect(server.requests.count == 1)
        #expect(try history.fetchCorrections().isEmpty)
    }

    @Test("Out-of-order delayed HTTP reply is rejected in favor of a fresh on-demand check")
    func staleResponseRejected() async throws {
        let server = MockOpenRouterServer { request in
            let user = requestUserText(request)
            if user.contains("herbate") {
                return .chatCompletion(
                    content: suggestionJSON("Lubię kawę i herbatę.", "Nowa odpowiedź.", "spelling")
                )
            }
            Thread.sleep(forTimeInterval: 0.25)
            return .chatCompletion(
                content: suggestionJSON("Lubię kawę.", "Stara odpowiedź.", "spelling")
            )
        }
        try await server.start()
        defer { server.stop() }

        let first = "Lubie kawe."
        let (window, textView) = makeTextView(first)
        defer { window.close() }
        let surface = NSTextViewSurface(textView: textView)
        let history = try HistoryStore(path: ":memory:")
        let coordinator = makeCoordinator(server: server, surface: surface, history: history)

        coordinator.fieldChanged(try #require(surface.currentSnapshot()))
        coordinator.triggerCheck()
        #expect(await waitUntil(timeout: 2) { server.requests.count == 1 })

        let second = "Lubie kawe i herbate."
        textView.string = second
        textView.setSelectedRange(NSRange(location: (second as NSString).length, length: 0))
        coordinator.fieldChanged(try #require(surface.currentSnapshot()))
        #expect(coordinator.phase == .idle)
        coordinator.triggerCheck()

        // Second reply returns fast; then the delayed first reply must be ignored.
        #expect(await waitUntil(timeout: 2) { coordinator.currentSuggestion?.original == second })
        try await Task.sleep(nanoseconds: 380_000_000)
        #expect(server.requests.count == 2)
        #expect(coordinator.currentSuggestion?.original == second)
        #expect(coordinator.currentSuggestion?.suggested == "Lubię kawę i herbatę.")
        #expect(coordinator.phase.suggestion != nil)
        #expect(textView.string == second)
        #expect(try history.fetchCorrections().isEmpty)
    }

    @Test("Mock HTTP 429 error surfaces typed error and keeps NSTextView text untouched")
    func rateLimitErrorE2E() async throws {
        let server = MockOpenRouterServer { _ in
            MockHTTPResponse(
                status: 429,
                headers: ["Content-Type": "application/json", "Retry-After": "5"],
                body: Data(#"{"error":{"message":"Too many requests from fixture-key-not-real"}}"#.utf8)
            )
        }
        try await server.start()
        defer { server.stop() }

        let original = "Lubie kawe."
        let (window, textView) = makeTextView(original)
        defer { window.close() }
        let surface = NSTextViewSurface(textView: textView)
        let history = try HistoryStore(path: ":memory:")
        let coordinator = makeCoordinator(server: server, surface: surface, history: history)

        coordinator.fieldChanged(try #require(surface.currentSnapshot()))
        coordinator.triggerCheck()
        #expect(await waitUntil(timeout: 3) { coordinator.phase.error == .rateLimited(retryAfter: 5) })
        #expect(textView.string == original)
        #expect(server.requests.count == 1)
        #expect(try history.fetchCorrections().isEmpty)

        coordinator.dismissError()
        #expect(coordinator.phase == .idle)
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(textView.string == original)
        #expect(coordinator.phase == .idle)
    }

    @Test("Short dictated English sentence reaches the checker on demand")
    func shortEnglishSentenceReachesChecker() async throws {
        let original = "Can you hear me?"
        let server = MockOpenRouterServer { request in
            let user = requestUserText(request)
            let suggestion = user.contains(original) ? "Can you hear me now?" : user
            return .chatCompletion(
                content: suggestionJSON(suggestion, "Clarified the phrase.", "style")
            )
        }
        try await server.start()
        defer { server.stop() }

        let (window, textView) = makeTextView(original)
        defer { window.close() }
        let surface = NSTextViewSurface(textView: textView)
        let history = try HistoryStore(path: ":memory:")
        let coordinator = makeCoordinator(server: server, surface: surface, history: history)

        coordinator.fieldChanged(try #require(surface.currentSnapshot()))
        coordinator.triggerCheck()
        #expect(await waitUntil(timeout: 3) { coordinator.phase.suggestion != nil })
        #expect(coordinator.currentSuggestion?.original == original)
        #expect(coordinator.currentSuggestion?.suggested == "Can you hear me now?")
        #expect(server.requests.count == 1)
        #expect(requestUserText(try #require(server.requests.first)).contains(original))
        #expect(try history.stats(range: .allTime).sentencesChecked == 1)
    }

    @Test("Flattened multiline suggestion keeps original blank lines and applies language fixes")
    func flattenedMultilineSuggestionPreservesFormatting() async throws {
        let original = """
            easiest way to find an app people will pay for:

            1. go to [https://github.com/search](https://t.co/uvlYnbRJpb)
            2. paste this:

            is:issue is:open "willing to pay" sort=reactions-+1-desc

            7,100 open issues, most upvoted first

            one person there wants to pay for a gantt chart. 894 people upvoted it

            two more to try:

            "happy to pay" → 1,600 issues
            "i would pay for" → 2,800 issues

            read the comments before you build. some are 7 years old and still ope

            follow this advice to search for a clear pain people are asking to be solved, you can use other variations of phrase searches and other platforms as well, apply a pain searching for solving with software lens through this and research.
            """
        let flattened = """
            easiest way to find an app people will pay for:
            1. go to [https://github.com/search](https://t.co/uvlYnbRJpb)
            2. paste this:
            is:issue is:open "willing to pay" sort=reactions-+1-desc
            7,100 open issues, most upvoted first
            one person there wants to pay for a gantt chart. 894 people upvoted it
            two more to try:
            "happy to pay" → 1,600 issues
            "i would pay for" → 2,800 issues
            read the comments before you build. Some are 7 years old and still open.
            Follow this advice to search for a clear pain that people are asking to be solved. You can use other variations of phrase searches and other platforms as well; apply a pain-searching lens for solving with software through this and research.
            """
        let expected = """
            easiest way to find an app people will pay for:

            1. go to [https://github.com/search](https://t.co/uvlYnbRJpb)
            2. paste this:

            is:issue is:open "willing to pay" sort=reactions-+1-desc

            7,100 open issues, most upvoted first

            one person there wants to pay for a gantt chart. 894 people upvoted it

            two more to try:

            "happy to pay" → 1,600 issues
            "i would pay for" → 2,800 issues

            read the comments before you build. Some are 7 years old and still open.

            Follow this advice to search for a clear pain that people are asking to be solved. You can use other variations of phrase searches and other platforms as well; apply a pain-searching lens for solving with software through this and research.
            """
        let server = MockOpenRouterServer { request in
            let user = requestUserText(request)
            if user.contains("easiest way to find an app") {
                return .chatCompletion(
                    content: suggestionJSON(flattened, "Fixed capitalization, punctuation, and grammar.", "syntax")
                )
            }
            return .chatCompletion(content: suggestionJSON(user, "No changes.", "style"))
        }
        try await server.start()
        defer { server.stop() }

        let (window, textView) = makeTextView(original)
        defer { window.close() }
        textView.setSelectedRange(NSRange(location: 0, length: (original as NSString).length))
        let surface = NSTextViewSurface(textView: textView)
        let history = try HistoryStore(path: ":memory:")
        let coordinator = makeCoordinator(server: server, surface: surface, history: history)

        coordinator.fieldChanged(try #require(surface.currentSnapshot()))
        coordinator.triggerCheck()
        #expect(await waitUntil(timeout: 3) { coordinator.phase.suggestion != nil })
        let suggestion = try #require(coordinator.currentSuggestion)
        #expect(suggestion.original == original)
        #expect(requestUserText(try #require(server.requests.first)).contains(original))
        #expect(suggestion.suggested == expected)
        #expect(coordinator.previewText == expected)
        #expect(original.components(separatedBy: "\n").count == expected.components(separatedBy: "\n").count)

        coordinator.acceptSuggestion()
        #expect(coordinator.phase == .idle)
        #expect(textView.string == expected)
        let records = try history.fetchCorrections()
        #expect(records.count == 1)
        #expect(records.first?.suggestion == expected)
    }

    @Test("Caret inside an unselected paragraph checks every sentence in one request")
    func cursorChecksWholeParagraph() async throws {
        let original = "The first sentence have an error. The second sentence also have an error."
        let expected = "The first sentence has an error. The second sentence also has an error."
        let server = MockOpenRouterServer { request in
            let user = requestUserText(request)
            if user.contains(original) {
                return .chatCompletion(
                    content: suggestionJSON(expected, "Fixed subject-verb agreement.", "grammar")
                )
            }
            return .chatCompletion(content: suggestionJSON(user, "No changes.", "style"))
        }
        try await server.start()
        defer { server.stop() }

        let (window, textView) = makeTextView(original)
        defer { window.close() }
        textView.setSelectedRange(NSRange(location: 10, length: 0))
        let surface = NSTextViewSurface(textView: textView)
        let history = try HistoryStore(path: ":memory:")
        let coordinator = makeCoordinator(server: server, surface: surface, history: history)

        coordinator.fieldChanged(try #require(surface.currentSnapshot()))
        coordinator.triggerCheck()
        #expect(await waitUntil(timeout: 3) { coordinator.phase.suggestion != nil })
        let suggestion = try #require(coordinator.currentSuggestion)
        #expect(suggestion.original == original)
        #expect(suggestion.suggested == expected)
        #expect(server.requests.count == 1)
        #expect(requestUserText(try #require(server.requests.first)).contains(original))

        coordinator.acceptSuggestion()
        #expect(textView.string == expected)
    }

    @Test("Pure English typed into NSTextView uses English prompt in auto mode and stays idle in polishOnly")
    func gateE2E() async throws {
        let server = MockOpenRouterServer { _ in
            .chatCompletion(
                content: suggestionJSON(
                    "She depends on her team.",
                    "Fixed agreement and preposition.",
                    "inflection"
                )
            )
        }
        try await server.start()
        defer { server.stop() }

        let (window, textView) = makeTextView("She depend from her team.")
        defer { window.close() }
        let surface = NSTextViewSurface(textView: textView)
        let history = try HistoryStore(path: ":memory:")

        let polishOnlyCoordinator = makeCoordinator(
            server: server,
            surface: surface,
            history: history,
            languageMode: .polishOnly
        )
        polishOnlyCoordinator.fieldChanged(try #require(surface.currentSnapshot()))
        polishOnlyCoordinator.triggerCheck()
        #expect(polishOnlyCoordinator.phase == .notice(.languageDisabled))
        #expect(polishOnlyCoordinator.lastSuppression == .languageDisabled)
        try await Task.sleep(nanoseconds: 60_000_000)
        #expect(server.requests.isEmpty)

        let autoCoordinator = makeCoordinator(
            server: server,
            surface: surface,
            history: history,
            languageMode: .auto
        )
        autoCoordinator.fieldChanged(try #require(surface.currentSnapshot()))
        #expect(autoCoordinator.phase == .idle)
        autoCoordinator.triggerCheck()
        #expect(await waitUntil(timeout: 3) { autoCoordinator.phase.suggestion != nil })
        #expect(autoCoordinator.currentSuggestion?.language == .english)
        #expect(server.requests.count == 1)
        let messages = try #require(server.requests.first?.jsonBody["messages"] as? [[String: Any]])
        let system = try #require(messages.first?["content"] as? String)
        #expect(system.contains("English proofreading editor"))
        #expect(system.contains("strictly in English"))
        autoCoordinator.acceptSuggestion()
        #expect(textView.string == "She depends on her team.")
        #expect(try history.fetchCorrections(language: .english).count == 1)
    }
}
