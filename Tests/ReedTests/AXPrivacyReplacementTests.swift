import AppKit
import Foundation
import ReedCore
import ReedKit
import Testing

@testable import ReedKit

@Suite("Native AX privacy and replacement safety")
struct AXPrivacyReplacementTests {
    @Test("Focus, app activation, caret motion and preexisting text never emit field changes")
    func focusAndPreexistingTextSilent() {
        let (watcher, workspace, ax, observation) = makeFakeWatcher()
        let app = AXAppIdentity(pid: 4242, bundleID: "com.apple.TextEdit")
        let element = FakeAXElement(
            id: "field-1",
            value: "To jest gotowe zdanie.",
            selection: NSRange(location: 22, length: 0)
        )
        workspace.frontmost = app
        ax.focusedByPID[app.pid] = element
        var changes: [FieldSnapshot] = []
        var selections: [NSRange] = []
        watcher.onFieldChanged = { changes.append($0) }
        watcher.onSelectionChanged = { selections.append($0) }

        watcher.start()
        #expect(changes.isEmpty)

        workspace.activate(app)
        #expect(changes.isEmpty)

        element.selection = NSRange(location: 3, length: 0)
        observation.triggerElement(element, kAXSelectedTextChangedNotification as String)
        #expect(changes.isEmpty)
        #expect(selections.count == 1)

        observation.triggerElement(element, kAXValueChangedNotification as String)
        observation.triggerFocusChanged()
        workspace.activate(app)
        #expect(changes.isEmpty)
        #expect(element.valueReadCount >= 1)
    }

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

        // The bridge still reports untrusted: a stale true signal must not attach.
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

    @Test("Only a real changed editable value emits a minimized sentence snapshot")
    func realChangedValueEmitsSentence() {
        let (watcher, workspace, ax, observation) = makeFakeWatcher()
        let app = AXAppIdentity(pid: 3003, bundleID: "com.apple.TextEdit")
        let baseline = "Pierwsze zdanie. Ostatnie zdanie."
        let element = FakeAXElement(id: "field-a", value: baseline)
        workspace.frontmost = app
        ax.focusedByPID[app.pid] = element
        var changes: [FieldSnapshot] = []
        watcher.onFieldChanged = { changes.append($0) }
        watcher.start()
        #expect(changes.isEmpty)

        let updated = "Pierwsze zdanie. Wczoraj poszłem do sklepu. Ostatnie zdanie."
        let sentence = (updated as NSString).range(of: "Wczoraj poszłem do sklepu.")
        element.value = updated
        element.selection = NSRange(location: sentence.location + sentence.length, length: 0)
        observation.triggerElement(element, kAXValueChangedNotification as String)

        #expect(changes.count == 1)
        let snapshot = changes[0]
        #expect(snapshot.text == updated)
        #expect(snapshot.sentenceRange == sentence)
        #expect(snapshot.sentenceText == "Wczoraj poszłem do sklepu.")

        element.selection = NSRange(location: 0, length: 0)
        observation.triggerElement(element, kAXSelectedTextChangedNotification as String)
        observation.triggerElement(element, kAXValueChangedNotification as String)
        #expect(changes.count == 1)

        let editedFirst = "Pierwsze zdanie jest inne. Wczoraj poszłem do sklepu. Ostatnie zdanie."
        element.value = editedFirst
        element.selection = NSRange(location: 5, length: 0)
        observation.triggerElement(element, kAXValueChangedNotification as String)
        #expect(changes.count == 2)
        #expect(changes[1].sentenceText == "Pierwsze zdanie jest inne.")
        #expect(changes[1].sentenceRange == (editedFirst as NSString).range(of: "Pierwsze zdanie jest inne."))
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

        // External value change without a notification must fail closed.
        element.value = original + " Zmiana"
        #expect(!watcher.replaceFocusedText(replacement))
        #expect(element.setValueCalls.isEmpty)
        element.value = original

        // Selection drift fails closed.
        element.selection = NSRange(location: 2, length: 0)
        #expect(!watcher.replaceFocusedText(replacement))
        #expect(element.setValueCalls.isEmpty)
        element.selection = selection

        // Focus drift fails closed.
        let other = FakeAXElement(id: "other", value: original, selection: selection)
        ax.focusedByPID[app.pid] = other
        #expect(!watcher.replaceFocusedText(replacement))
        #expect(element.setValueCalls.isEmpty)
        ax.focusedByPID[app.pid] = element

        // App switch fails closed.
        workspace.frontmost = AXAppIdentity(pid: 9999, bundleID: "com.apple.mail")
        #expect(!watcher.replaceFocusedText(replacement))
        #expect(element.setValueCalls.isEmpty)
        workspace.frontmost = app

        // A policy change to sensitive metadata fails before reading text.
        let readsBefore = element.valueReadCount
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
        #expect(readsBefore >= 0)

        // Restoring a clean context permits the write.
        element.valueReadCount = 0
        #expect(watcher.replaceFocusedText(replacement))
        #expect(element.value == newFull)
        #expect(element.valueReadCount >= 1)
        #expect(element.selection == newSelection)
        #expect(observation.attachedPID == app.pid)
    }

    @Test("Own replacement echo is suppressed and preserves surrounding sentences")
    func replacementSuppressesEchoAndPreservesSurroundings() {
        let (watcher, workspace, ax, observation) = makeFakeWatcher()
        let app = AXAppIdentity(pid: 5005, bundleID: "com.apple.TextEdit")
        let original = "Pierwsze zdanie. Wczoraj poszłem do sklepu. Ostatnie zdanie."
        let sentenceRange = (original as NSString).range(of: "Wczoraj poszłem do sklepu.")
        let selection = NSRange(location: sentenceRange.location + sentenceRange.length, length: 0)
        let element = FakeAXElement(id: "field-echo", value: original, selection: selection)
        workspace.frontmost = app
        ax.focusedByPID[app.pid] = element
        var changes: [FieldSnapshot] = []
        watcher.onFieldChanged = { changes.append($0) }
        watcher.start()

        ax.onFieldMutated = { mutated, notification in
            observation.triggerElement(mutated, notification)
        }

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
        #expect(changes.isEmpty)
        #expect(element.value == newFull)
        #expect((newFull as NSString).substring(to: sentenceRange.location) == "Pierwsze zdanie. ")
        #expect(
            (newFull as NSString).substring(from: sentenceRange.location + newSentence.utf16.count)
                == " Ostatnie zdanie.")

        // The replacement echo in state machine is also filtered before a new edit can upload.
        element.value = newFull + " Dalej"
        element.selection = NSRange(location: (element.value as NSString).length, length: 0)
        observation.triggerElement(element, kAXValueChangedNotification as String)
        #expect(changes.count == 1)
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

    @Test("Switching focus between editable fields notifies focus loss once and before reading the new field")
    func focusChangeNotifiesFocusLost() {
        let (watcher, workspace, ax, observation) = makeFakeWatcher()
        let app = AXAppIdentity(pid: 5151, bundleID: "com.apple.TextEdit")
        let first = FakeAXElement(id: "first", value: "Pierwsze zdanie.")
        let second = FakeAXElement(id: "second", value: "Drugie zdanie.")
        workspace.frontmost = app
        ax.focusedByPID[app.pid] = first
        var focusLosses = 0
        var secondValueReadsAtFocusLoss: Int?
        watcher.onFocusLost = {
            focusLosses += 1
            if focusLosses == 1 {
                secondValueReadsAtFocusLoss = second.valueReadCount
            }
        }
        watcher.start()
        #expect(focusLosses == 0)

        observation.triggerFocusChanged()
        #expect(focusLosses == 0)

        ax.focusedByPID[app.pid] = second
        observation.triggerFocusChanged()
        #expect(focusLosses == 1)
        #expect(secondValueReadsAtFocusLoss == 0)

        observation.triggerFocusChanged()
        #expect(focusLosses == 1)

        let sensitive = FakeAXElement(
            id: "new-password",
            metadata: AXFieldMetadata(
                role: "AXTextField",
                subrole: "AXSecureTextField",
                placeholder: nil,
                title: nil,
                help: nil,
                description: nil
            ),
            value: "sekret"
        )
        ax.focusedByPID[app.pid] = sensitive
        observation.triggerFocusChanged()
        #expect(focusLosses == 2)
        #expect(sensitive.valueReadCount == 0)

        let terminal = AXAppIdentity(pid: 6161, bundleID: "com.apple.Terminal")
        let terminalField = FakeAXElement(id: "terminal-field", value: "haslo")
        ax.focusedByPID[terminal.pid] = terminalField
        workspace.activate(terminal)
        #expect(focusLosses == 2)
        #expect(terminalField.valueReadCount == 0)
    }
}

@Suite("Watcher and coordinator integration")
@MainActor
struct WatcherCoordinatorIntegrationTests {
    @Test(
        "Typing, focus, selection, sensitive fields and excluded apps create zero requests; on-demand check sends sentence only"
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
            if text == "Lubie kawe." {
                return SuggestionPayload(
                    suggestion: "Lubię kawę.",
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
        let sentenceRange = (edited as NSString).range(of: "Lubie kawe.")
        element.value = edited
        element.selection = NSRange(location: sentenceRange.location + sentenceRange.length, length: 0)
        observation.triggerElement(element, kAXValueChangedNotification as String)

        try await Task.sleep(nanoseconds: 30_000_000)
        #expect(client.requests.isEmpty)
        #expect(coordinator.phase == .idle)

        coordinator.triggerCheck()
        #expect(await waitUntil { coordinator.currentSuggestion != nil })
        #expect(client.requests == ["Lubie kawe."])
        let suggestion = try #require(coordinator.currentSuggestion)
        #expect(suggestion.original == "Lubie kawe.")
        #expect(suggestion.sentenceRange == sentenceRange)

        coordinator.acceptSuggestion()
        let expected = "To jest gotowe zdanie. Lubię kawę."
        #expect(element.value == expected)
        #expect(element.selection == NSRange(location: sentenceRange.location + "Lubię kawę.".utf16.count, length: 0))
        try await Task.sleep(nanoseconds: 40_000_000)
        #expect(client.requests.count == 1)
        #expect(coordinator.phase == .idle)
        let records = try history.fetchCorrections()
        #expect(records.count == 1)
        #expect(records[0].original == "Lubie kawe.")
        #expect(records[0].suggestion == "Lubię kawę.")
    }

    @Test("Zero-width and zero-height AX field frames are discarded")
    func zeroSizeFieldFrameDiscarded() throws {
        let (watcher, workspace, ax, _) = makeFakeWatcher()
        let app = AXAppIdentity(pid: 8010, bundleID: "com.apple.TextEdit")
        let element = FakeAXElement(
            id: "zero-frame",
            value: "Lubie kawe.",
            frame: CGRect(x: 10, y: 20, width: 0, height: 40)
        )
        workspace.frontmost = app
        ax.focusedByPID[app.pid] = element
        watcher.start()

        let zeroWidth = try #require(watcher.captureCurrentFocusedSnapshot())
        #expect(zeroWidth.fieldFrame == nil)

        element.frame = CGRect(x: 10, y: 20, width: 200, height: 0)
        let zeroHeight = try #require(watcher.captureCurrentFocusedSnapshot())
        #expect(zeroHeight.fieldFrame == nil)

        let validFrame = CGRect(x: 10, y: 20, width: 200, height: 44)
        element.frame = validFrame
        let valid = try #require(watcher.captureCurrentFocusedSnapshot())
        #expect(valid.fieldFrame == validFrame)
    }

    @Test("On-demand capture reads the live focused field and ignores excluded or sensitive targets")
    func captureCurrentFocusedSnapshotIsOnDemandAndSafe() throws {
        let (watcher, workspace, ax, observation) = makeFakeWatcher()
        let app = AXAppIdentity(pid: 8009, bundleID: "com.apple.TextEdit")
        let element = FakeAXElement(
            id: "live-capture",
            value: "Pierwsze zdanie. Lubie kawe.",
            selection: NSRange(location: 29, length: 0)
        )
        workspace.frontmost = app
        ax.focusedByPID[app.pid] = element
        watcher.start()

        let snapshot = try #require(watcher.captureCurrentFocusedSnapshot())
        #expect(snapshot.text == "Pierwsze zdanie. Lubie kawe.")
        #expect(snapshot.sentenceText == "Lubie kawe.")
        #expect(snapshot.fieldID.hasPrefix("\(app.pid):"))

        element.value = "Pierwsze zdanie. Lubie kawe. Dalej."
        element.selection = NSRange(location: (element.value as NSString).length, length: 0)
        let edited = try #require(watcher.captureCurrentFocusedSnapshot())
        #expect(edited.sentenceText == "Dalej.")

        element.metadata = AXFieldMetadata(
            role: "AXTextField",
            subrole: "AXSecureTextField",
            placeholder: nil,
            title: nil,
            help: nil,
            description: nil
        )
        #expect(watcher.captureCurrentFocusedSnapshot() == nil)

        element.metadata = AXFieldMetadata(
            role: "AXTextArea",
            subrole: nil,
            placeholder: nil,
            title: nil,
            help: nil,
            description: nil
        )
        let terminal = AXAppIdentity(pid: 9008, bundleID: "com.apple.Terminal")
        workspace.frontmost = terminal
        #expect(watcher.captureCurrentFocusedSnapshot() == nil)
        _ = observation
    }
}
