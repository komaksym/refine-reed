import AppKit
import Foundation
import ReedCore
import ReedKit
import Testing

@testable import ReedKit

@Suite("Native AX privacy and replacement safety")
struct AXPrivacyReplacementTests {
    @Test("Trust grant attaches the watcher and revocation clears the active field")
    func trustSyncAttachesAndDetachesWatcher() {
        let (watcher, workspace, ax, observation) = makeFakeWatcher()
        let app = AXAppIdentity(pid: 6151, bundleID: "com.apple.TextEdit")
        let element = FakeAXElement(id: "field-trust", value: "Gotowe zdanie.")
        workspace.frontmost = app
        workspace.trusted = false
        ax.focusedByPID[app.pid] = element
        var changes: [FieldSnapshot] = []
        var focusLost = 0
        watcher.onFieldChanged = { changes.append($0) }
        watcher.onFocusLost = { focusLost += 1 }

        watcher.start()
        #expect(element.valueReadCount == 0)
        #expect(observation.attachedPID == nil)
        #expect(observation.observed.isEmpty)

        watcher.syncAccessibilityTrust(isTrusted: true)
        #expect(observation.attachedPID == nil)
        #expect(observation.observed.isEmpty)

        workspace.trusted = true
        watcher.syncAccessibilityTrust(isTrusted: true)
        #expect(observation.attachedPID == app.pid)
        #expect(observation.observed.count == 1)
        #expect(element.valueReadCount >= 1)

        element.value = "Gotowe zdanie. Lubie kawe."
        observation.triggerElement(element, kAXValueChangedNotification as String)
        #expect(changes.count == 1)

        workspace.trusted = false
        watcher.syncAccessibilityTrust(isTrusted: false)
        #expect(observation.attachedPID == nil)
        #expect(observation.observed.isEmpty)
        #expect(focusLost == 1)

        element.value = "Gotowe zdanie. Lubie kawe. Jeszcze."
        observation.triggerElement(element, kAXValueChangedNotification as String)
        #expect(changes.count == 1)

        workspace.trusted = true
        watcher.retryAttachment()
        #expect(observation.attachedPID == app.pid)
    }

    @Test("Excluded apps and sensitive fields never read text")
    func excludedAndSensitiveNeverReadText() {
        let (watcher, workspace, ax, observation) = makeFakeWatcher()
        let terminal = AXAppIdentity(pid: 1001, bundleID: "com.apple.Terminal")
        let secret = FakeAXElement(id: "terminal-field", value: "haslo-sekret")
        ax.focusedByPID[terminal.pid] = secret
        workspace.frontmost = terminal
        var changes: [FieldSnapshot] = []
        watcher.onFieldChanged = { changes.append($0) }

        watcher.start()
        #expect(changes.isEmpty)
        #expect(secret.valueReadCount == 0)
        observation.triggerElement(secret, kAXValueChangedNotification as String)
        #expect(secret.valueReadCount == 0)

        let writer = AXAppIdentity(pid: 2002, bundleID: "com.apple.TextEdit")
        let allowed = FakeAXElement(id: "allowed", value: "Gotowe zdanie.")
        ax.focusedByPID[writer.pid] = allowed
        workspace.activate(writer)
        #expect(allowed.valueReadCount >= 1)

        let sensitiveFields: [(id: String, metadata: AXFieldMetadata)] = [
            (
                "secure",
                AXFieldMetadata(
                    role: "AXTextField",
                    subrole: "AXSecureTextField",
                    placeholder: nil,
                    title: nil,
                    help: nil,
                    description: nil
                )
            ),
            (
                "confirm",
                AXFieldMetadata(
                    role: "AXTextField",
                    subrole: nil,
                    placeholder: "Potwierdzenie hasła",
                    title: nil,
                    help: nil,
                    description: nil
                )
            ),
            (
                "haslo",
                AXFieldMetadata(
                    role: "AXTextField",
                    subrole: nil,
                    placeholder: "Hasło",
                    title: nil,
                    help: nil,
                    description: nil
                )
            ),
        ]
        for field in sensitiveFields {
            let element = FakeAXElement(id: field.id, metadata: field.metadata, value: "tajne-haslo")
            ax.focusedByPID[writer.pid] = element
            observation.triggerFocusChanged()
            #expect(element.valueReadCount == 0, "Sensitive field \(field.id) must not be read")
            element.value = "tajne-haslo-2"
            observation.triggerElement(element, kAXValueChangedNotification as String)
            #expect(element.valueReadCount == 0)
        }
        #expect(changes.isEmpty)
    }

    @Test("Replacement re-acquires context and fails closed on app, focus, value, selection or policy change")
    func replacementFailsClosed() {
        let (watcher, workspace, ax, observation) = makeFakeWatcher()
        let app = AXAppIdentity(pid: 4004, bundleID: "com.apple.TextEdit")
        let original = "Pierwsze zdanie. Wczoraj poszłem do sklepu. Ostatnie zdanie."
        let sentenceRange = (original as NSString).range(of: "Wczoraj poszłem do sklepu.")
        let selection = NSRange(location: sentenceRange.location + sentenceRange.length, length: 0)
        let element = FakeAXElement(id: "field-r", value: original, selection: selection)
        workspace.frontmost = app
        ax.focusedByPID[app.pid] = element
        watcher.start()

        let newFull = (original as NSString).replacingCharacters(
            in: sentenceRange,
            with: "Wczoraj poszedłem do sklepu."
        )
        let newSelection = NSRange(location: sentenceRange.location + 25, length: 0)
        let replacement = TextReplacement(
            fieldID: "\(app.pid):\(element.elementHash)",
            appBundleID: app.bundleID ?? "",
            expectedText: original,
            expectedSelection: selection,
            expectedSentence: "Wczoraj poszłem do sklepu.",
            sentenceRange: sentenceRange,
            newText: newFull,
            selection: newSelection
        )

        element.value = original + " Zmiana"
        #expect(!watcher.replaceFocusedText(replacement))
        #expect(element.setValueCalls.isEmpty)
        element.value = original

        element.selection = NSRange(location: 2, length: 0)
        #expect(!watcher.replaceFocusedText(replacement))
        #expect(element.setValueCalls.isEmpty)
        element.selection = selection

        let other = FakeAXElement(id: "other", value: original, selection: selection)
        ax.focusedByPID[app.pid] = other
        #expect(!watcher.replaceFocusedText(replacement))
        #expect(element.setValueCalls.isEmpty)
        ax.focusedByPID[app.pid] = element

        workspace.frontmost = AXAppIdentity(pid: 9999, bundleID: "com.apple.mail")
        #expect(!watcher.replaceFocusedText(replacement))
        #expect(element.setValueCalls.isEmpty)
        workspace.frontmost = app

        element.metadata = AXFieldMetadata(
            role: "AXTextField",
            subrole: nil,
            placeholder: "Potwierdzenie hasła",
            title: nil,
            help: nil,
            description: nil
        )
        element.valueReadCount = 0
        #expect(!watcher.replaceFocusedText(replacement))
        #expect(element.valueReadCount == 0)
        #expect(element.setValueCalls.isEmpty)
        element.metadata = AXFieldMetadata(
            role: "AXTextArea",
            subrole: nil,
            placeholder: nil,
            title: nil,
            help: nil,
            description: nil
        )
        #expect(element.valueReadCount == 0)

        element.valueReadCount = 0
        #expect(watcher.replaceFocusedText(replacement))
        #expect(element.value == newFull)
        #expect(element.valueReadCount >= 1)
        #expect(element.selection == newSelection)
        #expect(observation.attachedPID == app.pid)
    }

    @Test("Fallback replaces only the target sentence and preserves surrounding text")
    func safeFallbackOnlyTargetSentence() {
        let (watcher, workspace, ax, observation) = makeFakeWatcher()
        let app = AXAppIdentity(pid: 6006, bundleID: "com.apple.TextEdit")
        let original = "Pierwsze zdanie. Wczoraj poszłem do sklepu. Ostatnie zdanie."
        let sentenceRange = (original as NSString).range(of: "Wczoraj poszłem do sklepu.")
        let selection = NSRange(location: sentenceRange.location + sentenceRange.length, length: 0)
        let element = FakeAXElement(id: "field-fallback", value: original, selection: selection)
        element.setValueSucceeds = false
        workspace.frontmost = app
        ax.focusedByPID[app.pid] = element
        ax.onFieldMutated = { mutated, notification in
            observation.triggerElement(mutated, notification)
        }
        var changes: [FieldSnapshot] = []
        watcher.onFieldChanged = { changes.append($0) }
        watcher.start()

        let newSentence = "Wczoraj poszedłem do sklepu."
        let newFull = (original as NSString).replacingCharacters(in: sentenceRange, with: newSentence)
        let newSelection = NSRange(location: sentenceRange.location + newSentence.utf16.count, length: 0)
        let replacement = TextReplacement(
            fieldID: "\(app.pid):\(element.elementHash)",
            appBundleID: app.bundleID ?? "",
            expectedText: original,
            expectedSelection: selection,
            expectedSentence: "Wczoraj poszłem do sklepu.",
            sentenceRange: sentenceRange,
            newText: newFull,
            selection: newSelection
        )
        #expect(watcher.replaceFocusedText(replacement))
        #expect(element.setValueCalls.count == 1)
        #expect(element.selectedTextCalls == [newSentence])
        #expect(element.selectedRangeCalls.first == sentenceRange)
        #expect(
            element.selectedRangeCalls.contains(NSRange(location: 0, length: (original as NSString).length)) == false)
        #expect(element.value == newFull)
        #expect((newFull as NSString).substring(to: sentenceRange.location) == "Pierwsze zdanie. ")
        #expect(
            (newFull as NSString).substring(from: sentenceRange.location + newSentence.utf16.count)
                == " Ostatnie zdanie.")
        #expect(changes.isEmpty)
    }
}

@Suite("Watcher and coordinator integration")
@MainActor
struct WatcherCoordinatorIntegrationTests {
    @Test(
        "Typing, focus, selection, sensitive fields and excluded apps create zero requests; on-demand check sends the active paragraph only"
    )
    func zeroRequestsAndMinimizedApply() async throws {
        let (watcher, workspace, ax, observation) = makeFakeWatcher()
        let app = AXAppIdentity(pid: 8008, bundleID: "com.apple.TextEdit")
        let baseline = "To jest gotowe zdanie."
        let element = FakeAXElement(id: "live-field", value: baseline)
        workspace.frontmost = app
        ax.focusedByPID[app.pid] = element
        ax.onFieldMutated = { mutated, notification in
            observation.triggerElement(mutated, notification)
        }

        let surface = AXTextSurface(watcher: watcher)
        let history = try HistoryStore(path: ":memory:")
        let client = RecordingSuggestionClient { text in
            if text == "To jest gotowe zdanie. Lubie kawe." {
                return SuggestionPayload(
                    suggestion: "To jest gotowe zdanie. Lubię kawę.",
                    explanation: "Poprawiono diakrytyki.",
                    category: .spelling
                )
            }
            return SuggestionPayload(suggestion: text, explanation: "Bez zmian.", category: .style)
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
        watcher.onFieldChanged = { snapshot in
            coordinator.fieldChanged(snapshot)
        }
        watcher.onSelectionChanged = { selection in
            coordinator.selectionChanged(selection)
        }
        watcher.onFocusLost = {
            coordinator.focusLost()
        }

        watcher.start()
        try await Task.sleep(nanoseconds: 30_000_000)
        #expect(client.requests.isEmpty)
        #expect(coordinator.phase == .idle)

        element.selection = NSRange(location: 2, length: 0)
        observation.triggerElement(element, kAXSelectedTextChangedNotification as String)
        try await Task.sleep(nanoseconds: 30_000_000)
        #expect(client.requests.isEmpty)

        let sensitive = FakeAXElement(
            id: "confirm-password",
            metadata: AXFieldMetadata(
                role: "AXTextField",
                subrole: nil,
                placeholder: "Potwierdzenie hasła",
                title: nil,
                help: nil,
                description: nil
            ),
            value: "sekret"
        )
        ax.focusedByPID[app.pid] = sensitive
        observation.triggerFocusChanged()
        sensitive.value = "sekret2"
        observation.triggerElement(sensitive, kAXValueChangedNotification as String)
        try await Task.sleep(nanoseconds: 30_000_000)
        #expect(sensitive.valueReadCount == 0)
        #expect(client.requests.isEmpty)
        coordinator.triggerCheck()
        #expect(coordinator.phase == .idle)

        let terminal = AXAppIdentity(pid: 9009, bundleID: "com.apple.Terminal")
        let terminalField = FakeAXElement(id: "terminal", value: "haslo")
        ax.focusedByPID[terminal.pid] = terminalField
        workspace.activate(terminal)
        observation.triggerElement(terminalField, kAXValueChangedNotification as String)
        try await Task.sleep(nanoseconds: 30_000_000)
        #expect(terminalField.valueReadCount == 0)
        #expect(client.requests.isEmpty)

        ax.focusedByPID[app.pid] = element
        workspace.activate(app)
        let edited = "To jest gotowe zdanie. Lubie kawe."
        let paragraphRange = NSRange(location: 0, length: (edited as NSString).length)
        element.value = edited
        element.selection = NSRange(location: paragraphRange.length, length: 0)
        observation.triggerElement(element, kAXValueChangedNotification as String)

        try await Task.sleep(nanoseconds: 30_000_000)
        #expect(client.requests.isEmpty)
        #expect(coordinator.phase == .idle)

        coordinator.triggerCheck()
        #expect(await waitUntil { coordinator.currentSuggestion != nil })
        #expect(client.requests == ["To jest gotowe zdanie. Lubie kawe."])
        let suggestion = try #require(coordinator.currentSuggestion)
        #expect(suggestion.original == "To jest gotowe zdanie. Lubie kawe.")
        #expect(suggestion.sentenceRange == paragraphRange)

        coordinator.acceptSuggestion()
        let expected = "To jest gotowe zdanie. Lubię kawę."
        #expect(element.value == expected)
        #expect(element.selection == NSRange(location: (expected as NSString).length, length: 0))
        try await Task.sleep(nanoseconds: 40_000_000)
        #expect(client.requests.count == 1)
        #expect(coordinator.phase == .idle)
        let records = try history.fetchCorrections()
        #expect(records.count == 1)
        #expect(records[0].original == "To jest gotowe zdanie. Lubie kawe.")
        #expect(records[0].suggestion == expected)
    }
}
