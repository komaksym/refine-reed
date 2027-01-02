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
        #expect(element.setValueCalls.isEmpty)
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
        #expect(element.setValueCalls.isEmpty)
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

    @Test("Selective edits preserve ProseMirror blank lines and Markdown when setValue collapses them")
    func selectiveEditsPreserveProseMirrorBlankLines() {
        let (watcher, workspace, ax, _) = makeFakeWatcher()
        let app = AXAppIdentity(pid: 7007, bundleID: "com.apple.Safari")
        let original =
            "First line with a tpyo.\n\nSecond line has anothr error.\n\n"
            + "See [the docs](https://example.com) for sort:reactions-+1-desc.\n\nFourth paragraph stays."
        let suggested =
            "First line with a typo.\n\nSecond line has another error.\n\n"
            + "See [the docs](https://example.com) for sort:reactions-+1-desc.\n\nFourth paragraph stays."
        let length = (original as NSString).length
        let selection = NSRange(location: length, length: 0)
        let element = FakeAXElement(id: "prosemirror-field", value: original, selection: selection)
        element.setValueTransform = { $0.replacingOccurrences(of: "\n\n", with: "\n") }
        workspace.frontmost = app
        ax.focusedByPID[app.pid] = element
        watcher.start()

        let edits = TextDiff.edits(original: original, suggestion: suggested)
        #expect(edits.count == 2)
        let replacement = TextReplacement(
            fieldID: "\(app.pid):\(element.elementHash)",
            appBundleID: app.bundleID ?? "",
            expectedText: original,
            expectedSelection: selection,
            expectedSentence: original,
            sentenceRange: NSRange(location: 0, length: length),
            newText: suggested,
            selection: NSRange(location: (suggested as NSString).length, length: 0),
            edits: edits
        )

        #expect(watcher.replaceFocusedText(replacement))
        #expect(element.setValueCalls.isEmpty)
        #expect(element.selectedTextCalls == ["another", "typo"])
        #expect(element.value == suggested)
        #expect(element.value.components(separatedBy: "\n\n").count == 4)
        #expect(element.value.contains("[the docs](https://example.com)"))
        #expect(element.value.contains("sort:reactions-+1-desc"))
        #expect(element.selection == NSRange(location: (suggested as NSString).length, length: 0))
    }

    @Test("Selective edits apply in Lexical when whole-field setValue is a silent no-op")
    func selectiveEditsApplyInLexicalWhenSetValueIsNoOp() {
        let (watcher, workspace, ax, observation) = makeFakeWatcher()
        let app = AXAppIdentity(pid: 7008, bundleID: "com.apple.Safari")
        let original = "First line with a tpyo.\n\nSecond line has anothr error."
        let suggested = "First line with a typo.\n\nSecond line has another error."
        let length = (original as NSString).length
        let selection = NSRange(location: length, length: 0)
        let element = FakeAXElement(id: "lexical-field", value: original, selection: selection)
        element.setValueIgnoresWrite = true
        workspace.frontmost = app
        ax.focusedByPID[app.pid] = element
        ax.onFieldMutated = { mutated, notification in
            observation.triggerElement(mutated, notification)
        }
        var changes: [FieldSnapshot] = []
        watcher.onFieldChanged = { changes.append($0) }
        watcher.start()

        let edits = TextDiff.edits(original: original, suggestion: suggested)
        #expect(edits.count == 2)
        let replacement = TextReplacement(
            fieldID: "\(app.pid):\(element.elementHash)",
            appBundleID: app.bundleID ?? "",
            expectedText: original,
            expectedSelection: selection,
            expectedSentence: original,
            sentenceRange: NSRange(location: 0, length: length),
            newText: suggested,
            selection: NSRange(location: (suggested as NSString).length, length: 0),
            edits: edits
        )

        #expect(watcher.replaceFocusedText(replacement))
        #expect(element.setValueCalls.isEmpty)
        #expect(element.value == suggested)
        #expect(element.selection == NSRange(location: (suggested as NSString).length, length: 0))
        #expect(changes.isEmpty)
    }

    @Test("Collapsing multiline setValue is rejected and restored when range selection fails")
    func multilineRefusesCollapsingSetValue() {
        let (watcher, workspace, ax, _) = makeFakeWatcher()
        let app = AXAppIdentity(pid: 7009, bundleID: "com.apple.Safari")
        let original = "First line with a tpyo.\n\nSecond line has anothr error."
        let suggested = "First line with a typo.\n\nSecond line has another error."
        let length = (original as NSString).length
        let selection = NSRange(location: length, length: 0)
        let element = FakeAXElement(id: "multiline-refusal", value: original, selection: selection)
        element.setSelectedRangeSucceeds = false
        element.setValueTransform = { $0.replacingOccurrences(of: "\n\n", with: "\n") }
        workspace.frontmost = app
        ax.focusedByPID[app.pid] = element
        watcher.start()

        let edits = TextDiff.edits(original: original, suggestion: suggested)
        #expect(edits.count == 2)
        let replacement = TextReplacement(
            fieldID: "\(app.pid):\(element.elementHash)",
            appBundleID: app.bundleID ?? "",
            expectedText: original,
            expectedSelection: selection,
            expectedSentence: original,
            sentenceRange: NSRange(location: 0, length: length),
            newText: suggested,
            selection: NSRange(location: (suggested as NSString).length, length: 0),
            edits: edits
        )

        #expect(watcher.replaceFocusedText(replacement) == false)
        #expect(element.setValueCalls == [suggested, original])
        #expect(element.selectedTextCalls.isEmpty)
        #expect(element.value == original.replacingOccurrences(of: "\n\n", with: "\n"))
        #expect(element.value != suggested)
        #expect(watcher.replaceFocusedText(replacement) == false)
        #expect(element.setValueCalls == [suggested, original])
    }

    @Test("Faithful multiline textarea setValue succeeds when range selection fails")
    func multilineTextareaFallsBackToFaithfulSetValue() {
        let (watcher, workspace, ax, _) = makeFakeWatcher()
        let app = AXAppIdentity(pid: 7012, bundleID: "com.google.Chrome")
        let original = "First line with a tpyo.\n\nSecond line has anothr error."
        let suggested = "First line with a typo.\n\nSecond line has another error."
        let length = (original as NSString).length
        let selection = NSRange(location: length, length: 0)
        let element = FakeAXElement(id: "multiline-textarea", value: original, selection: selection)
        element.setSelectedRangeSucceeds = false
        workspace.frontmost = app
        ax.focusedByPID[app.pid] = element
        watcher.start()

        let edits = TextDiff.edits(original: original, suggestion: suggested)
        let replacement = TextReplacement(
            fieldID: "\(app.pid):\(element.elementHash)",
            appBundleID: app.bundleID ?? "",
            expectedText: original,
            expectedSelection: selection,
            expectedSentence: original,
            sentenceRange: NSRange(location: 0, length: length),
            newText: suggested,
            selection: NSRange(location: (suggested as NSString).length, length: 0),
            edits: edits
        )

        #expect(watcher.replaceFocusedText(replacement))
        #expect(element.setValueCalls == [suggested])
        #expect(element.selectedTextCalls.isEmpty)
        #expect(element.value == suggested)
    }

    @Test("Selective edits wait for delayed selection and value settle")
    func selectiveEditsWaitForDelayedSettle() {
        let (watcher, workspace, ax, _) = makeFakeWatcher()
        let app = AXAppIdentity(pid: 7013, bundleID: "com.apple.Safari")
        let original = "First line with a tpyo.\n\nSecond line has anothr error."
        let suggested = "First line with a typo.\n\nSecond line has another error."
        let length = (original as NSString).length
        let selection = NSRange(location: length, length: 0)
        let element = FakeAXElement(id: "settle-selection", value: original, selection: selection)
        element.setValueIgnoresWrite = true
        element.selectionSettleReads = 2
        element.valueSettleReads = 1
        ax.settleMaxAttempts = 5
        workspace.frontmost = app
        ax.focusedByPID[app.pid] = element
        watcher.start()

        let edits = TextDiff.edits(original: original, suggestion: suggested)
        #expect(edits.count == 2)
        let replacement = TextReplacement(
            fieldID: "\(app.pid):\(element.elementHash)",
            appBundleID: app.bundleID ?? "",
            expectedText: original,
            expectedSelection: selection,
            expectedSentence: original,
            sentenceRange: NSRange(location: 0, length: length),
            newText: suggested,
            selection: NSRange(location: (suggested as NSString).length, length: 0),
            edits: edits
        )

        #expect(watcher.replaceFocusedText(replacement))
        #expect(element.setValueCalls.isEmpty)
        #expect(element.selectedTextCalls == ["another", "typo"])
        #expect(element.value == suggested)
        #expect(element.selection == NSRange(location: (suggested as NSString).length, length: 0))
    }

    @Test("Whole-field setValue waits for delayed value settle")
    func setValueWaitsForDelayedValueSettle() {
        let (watcher, workspace, ax, _) = makeFakeWatcher()
        let app = AXAppIdentity(pid: 7014, bundleID: "com.google.Chrome")
        let original = "First line with a tpyo.\n\nSecond line has anothr error."
        let suggested = "First line with a typo.\n\nSecond line has another error."
        let length = (original as NSString).length
        let selection = NSRange(location: length, length: 0)
        let element = FakeAXElement(id: "settle-value", value: original, selection: selection)
        element.setSelectedRangeSucceeds = false
        element.valueSettleReads = 2
        ax.settleMaxAttempts = 5
        workspace.frontmost = app
        ax.focusedByPID[app.pid] = element
        watcher.start()

        let edits = TextDiff.edits(original: original, suggestion: suggested)
        let replacement = TextReplacement(
            fieldID: "\(app.pid):\(element.elementHash)",
            appBundleID: app.bundleID ?? "",
            expectedText: original,
            expectedSelection: selection,
            expectedSentence: original,
            sentenceRange: NSRange(location: 0, length: length),
            newText: suggested,
            selection: NSRange(location: (suggested as NSString).length, length: 0),
            edits: edits
        )

        #expect(watcher.replaceFocusedText(replacement))
        #expect(element.setValueCalls == [suggested])
        #expect(element.selectedTextCalls.isEmpty)
        #expect(element.value == suggested)
    }

    @Test("Single-line replacement falls back to setValue when range selection fails")
    func singleLineFallsBackToSetValue() {
        let (watcher, workspace, ax, _) = makeFakeWatcher()
        let app = AXAppIdentity(pid: 7011, bundleID: "com.apple.TextEdit")
        let original = "Lubie kawe."
        let suggested = "Lubię kawę."
        let length = (original as NSString).length
        let selection = NSRange(location: length, length: 0)
        let element = FakeAXElement(id: "single-line-fallback", value: original, selection: selection)
        element.setSelectedRangeSucceeds = false
        workspace.frontmost = app
        ax.focusedByPID[app.pid] = element
        watcher.start()

        let edits = TextDiff.edits(original: original, suggestion: suggested)
        #expect(edits.count == 2)
        let replacement = TextReplacement(
            fieldID: "\(app.pid):\(element.elementHash)",
            appBundleID: app.bundleID ?? "",
            expectedText: original,
            expectedSelection: selection,
            expectedSentence: original,
            sentenceRange: NSRange(location: 0, length: length),
            newText: suggested,
            selection: NSRange(location: (suggested as NSString).length, length: 0),
            edits: edits
        )

        #expect(watcher.replaceFocusedText(replacement))
        #expect(element.setValueCalls == [suggested])
        #expect(element.selectedTextCalls.isEmpty)
        #expect(element.value == suggested)
    }

    @Test("Partial selective edit failure aborts without setValue and refreshes baseline silently")
    func partialSelectiveEditFailureAborts() {
        let (watcher, workspace, ax, observation) = makeFakeWatcher()
        let app = AXAppIdentity(pid: 7010, bundleID: "com.apple.Safari")
        let original = "First line with a tpyo.\n\nSecond line has anothr error."
        let suggested = "First line with a typo.\n\nSecond line has another error."
        let partiallyMutated = "First line with a tpyo.\n\nSecond line has another error."
        let length = (original as NSString).length
        let selection = NSRange(location: length, length: 0)
        let element = FakeAXElement(id: "partial-edit-field", value: original, selection: selection)
        element.setSelectedTextFailureOnCall = 2
        workspace.frontmost = app
        ax.focusedByPID[app.pid] = element
        ax.onFieldMutated = { mutated, notification in
            observation.triggerElement(mutated, notification)
        }
        var changes: [FieldSnapshot] = []
        watcher.onFieldChanged = { changes.append($0) }
        watcher.start()

        let edits = TextDiff.edits(original: original, suggestion: suggested)
        #expect(edits.count == 2)
        let replacement = TextReplacement(
            fieldID: "\(app.pid):\(element.elementHash)",
            appBundleID: app.bundleID ?? "",
            expectedText: original,
            expectedSelection: selection,
            expectedSentence: original,
            sentenceRange: NSRange(location: 0, length: length),
            newText: suggested,
            selection: NSRange(location: (suggested as NSString).length, length: 0),
            edits: edits
        )

        #expect(watcher.replaceFocusedText(replacement) == false)
        #expect(element.setValueCalls.isEmpty)
        #expect(element.selectedTextCalls == ["another", "typo"])
        #expect(element.value == partiallyMutated)
        #expect(changes.isEmpty)
        observation.triggerElement(element, kAXValueChangedNotification as String)
        #expect(changes.isEmpty)
    }

    @Test("Inline skill pill AX offset is inferred and aligned without touching the pill")
    func inlineSkillPillSelectionOffsetAligns() {
        let (watcher, workspace, ax, _) = makeFakeWatcher()
        let app = AXAppIdentity(pid: 7015, bundleID: "com.apple.Safari")
        let pill = "t3-pstack:correct"
        let original = "\(pill) aply the rule on questions."
        let suggested = "\(pill) apply the rule for questions."
        let originalLength = (original as NSString).length
        let selection = NSRange(location: originalLength, length: 0)
        let element = FakeAXElement(id: "inline-pill-field", value: original, selection: selection)
        element.selectionOffsetDelta = 1
        workspace.frontmost = app
        ax.focusedByPID[app.pid] = element

        let onRange = (original as NSString).range(of: "on ")
        element.selection = onRange
        #expect(ax.readSelectedText(of: element) == "n q")
        element.selection = selection

        watcher.start()

        let aplyRange = (original as NSString).range(of: "aply")
        let edits = [
            SelectiveEdit(id: 0, originalRange: aplyRange, originalText: "aply", replacement: "apply"),
            SelectiveEdit(id: 1, originalRange: onRange, originalText: "on ", replacement: "for "),
        ]
        let newSelection = NSRange(location: (suggested as NSString).length, length: 0)
        let replacement = TextReplacement(
            fieldID: "\(app.pid):\(element.elementHash)",
            appBundleID: app.bundleID ?? "",
            expectedText: original,
            expectedSelection: selection,
            expectedSentence: original,
            sentenceRange: NSRange(location: 0, length: originalLength),
            newText: suggested,
            selection: newSelection,
            edits: edits
        )

        #expect(watcher.replaceFocusedText(replacement))
        #expect(element.value == suggested)
        #expect(element.setValueCalls.isEmpty)
        #expect(element.selectedTextCalls == ["for ", "apply"])
        let pillRange = (suggested as NSString).range(of: pill)
        #expect(pillRange.location == 0)
        #expect(pillRange.length == (pill as NSString).length)
        #expect((element.value as NSString).substring(with: pillRange) == pill)
        #expect(element.value.contains("for questions."))
        #expect(element.selection == NSRange(location: newSelection.location - 1, length: 0))
    }

    @Test("Pure insertion alone infers inline pill offset from adjacent anchor")
    func pureInsertionInfersInlinePillOffsetFromAdjacentAnchor() {
        let (watcher, workspace, ax, _) = makeFakeWatcher()
        let app = AXAppIdentity(pid: 7019, bundleID: "com.apple.Safari")
        let pill = "t3-pstack:correct"
        let original = "\(pill) Read book now."
        let suggested = "\(pill) Read the book now."
        let length = (original as NSString).length
        let selection = NSRange(location: length, length: 0)
        let element = FakeAXElement(id: "pure-insertion-pill-field", value: original, selection: selection)
        element.selectionOffsetDelta = 1
        workspace.frontmost = app
        ax.focusedByPID[app.pid] = element
        watcher.start()

        let edits = TextDiff.edits(original: original, suggestion: suggested)
        #expect(edits.count == 1)
        #expect(edits.first?.length == 0)
        let suggestedLength = (suggested as NSString).length
        let replacement = TextReplacement(
            fieldID: "\(app.pid):\(element.elementHash)",
            appBundleID: app.bundleID ?? "",
            expectedText: original,
            expectedSelection: selection,
            expectedSentence: original,
            sentenceRange: NSRange(location: 0, length: length),
            newText: suggested,
            selection: NSRange(location: suggestedLength, length: 0),
            edits: edits
        )

        #expect(watcher.replaceFocusedText(replacement))
        #expect(element.value == suggested)
        #expect(element.setValueCalls.isEmpty)
        #expect(element.selectedTextCalls == ["the "])
        #expect(element.selection == NSRange(location: suggestedLength - 1, length: 0))
    }

    @Test("Pure insertion anchor mismatch fails closed and restores expected selection")
    func pureInsertionAnchorMismatchFailsClosed() {
        let (watcher, workspace, ax, _) = makeFakeWatcher()
        let app = AXAppIdentity(pid: 7020, bundleID: "com.apple.Safari")
        let pill = "t3-pstack:correct"
        let original = "\(pill) Read book now."
        let suggested = "\(pill) Read the book now."
        let length = (original as NSString).length
        let selection = NSRange(location: 4, length: 0)
        let element = FakeAXElement(id: "unalignable-pure-insertion", value: original, selection: selection)
        element.selectionOffsetDelta = 1
        element.selectedTextOverride = "garbage not in the field"
        element.setValueIgnoresWrite = true
        workspace.frontmost = app
        ax.focusedByPID[app.pid] = element
        watcher.start()

        let edits = TextDiff.edits(original: original, suggestion: suggested)
        #expect(edits.count == 1)
        #expect(edits.first?.length == 0)
        let replacement = TextReplacement(
            fieldID: "\(app.pid):\(element.elementHash)",
            appBundleID: app.bundleID ?? "",
            expectedText: original,
            expectedSelection: selection,
            expectedSentence: original,
            sentenceRange: NSRange(location: 0, length: length),
            newText: suggested,
            selection: NSRange(location: (suggested as NSString).length, length: 0),
            edits: edits
        )

        #expect(watcher.replaceFocusedText(replacement) == false)
        #expect(element.selectedTextCalls.isEmpty)
        #expect(element.value == original)
        #expect(element.setValueCalls == [suggested, original])
        #expect(element.selection == selection)
        #expect(element.selectedRangeCalls.last == selection)
    }

    @Test("Unalignable selected text mismatch fails closed and restores expected selection")
    func unalignableSelectedTextFailsClosed() {
        let (watcher, workspace, ax, _) = makeFakeWatcher()
        let app = AXAppIdentity(pid: 7016, bundleID: "com.apple.Safari")
        let original = "First line with a tpyo.\n\nSecond line has anothr error."
        let suggested = "First line with a typo.\n\nSecond line has another error."
        let length = (original as NSString).length
        let selection = NSRange(location: 4, length: 0)
        let element = FakeAXElement(id: "garbage-selection-field", value: original, selection: selection)
        element.selectedTextOverride = "garbage not in the field"
        element.setValueIgnoresWrite = true
        workspace.frontmost = app
        ax.focusedByPID[app.pid] = element
        watcher.start()

        let edits = TextDiff.edits(original: original, suggestion: suggested)
        let replacement = TextReplacement(
            fieldID: "\(app.pid):\(element.elementHash)",
            appBundleID: app.bundleID ?? "",
            expectedText: original,
            expectedSelection: selection,
            expectedSentence: original,
            sentenceRange: NSRange(location: 0, length: length),
            newText: suggested,
            selection: NSRange(location: (suggested as NSString).length, length: 0),
            edits: edits
        )

        #expect(watcher.replaceFocusedText(replacement) == false)
        #expect(element.selectedTextCalls.isEmpty)
        #expect(element.value == original)
        #expect(element.setValueCalls == [suggested, original])
        #expect(element.selection == selection)
        #expect(element.selectedRangeCalls.last == selection)
    }

    @Test("Lexical no-op setSelectedText during selective edits restores expected selection")
    func noOpSelectiveSetSelectedTextRestoresSelection() {
        let (watcher, workspace, ax, _) = makeFakeWatcher()
        let app = AXAppIdentity(pid: 7017, bundleID: "com.apple.Safari")
        let original = "First line with a tpyo.\n\nSecond line has anothr error."
        let suggested = "First line with a typo.\n\nSecond line has another error."
        let length = (original as NSString).length
        let selection = NSRange(location: length, length: 0)
        let element = FakeAXElement(id: "lexical-noop-selective", value: original, selection: selection)
        element.selectedTextNoOp = true
        workspace.frontmost = app
        ax.focusedByPID[app.pid] = element
        watcher.start()

        let edits = TextDiff.edits(original: original, suggestion: suggested)
        let replacement = TextReplacement(
            fieldID: "\(app.pid):\(element.elementHash)",
            appBundleID: app.bundleID ?? "",
            expectedText: original,
            expectedSelection: selection,
            expectedSentence: original,
            sentenceRange: NSRange(location: 0, length: length),
            newText: suggested,
            selection: NSRange(location: (suggested as NSString).length, length: 0),
            edits: edits
        )

        #expect(watcher.replaceFocusedText(replacement) == false)
        #expect(element.value == original)
        #expect(element.selectedTextCalls == ["another"])
        #expect(element.setValueCalls.isEmpty)
        #expect(element.selection == selection)
    }

    @Test("Lexical no-op setSelectedText during sentence fallback restores expected selection")
    func noOpSentenceSetSelectedTextRestoresSelection() {
        let (watcher, workspace, ax, _) = makeFakeWatcher()
        let app = AXAppIdentity(pid: 7018, bundleID: "com.apple.Safari")
        let original = "Pierwsze zdanie. Wczoraj poszłem do sklepu. Ostatnie zdanie."
        let sentenceRange = (original as NSString).range(of: "Wczoraj poszłem do sklepu.")
        let selection = NSRange(location: sentenceRange.location + sentenceRange.length, length: 0)
        let element = FakeAXElement(id: "lexical-noop-sentence", value: original, selection: selection)
        element.selectedTextNoOp = true
        workspace.frontmost = app
        ax.focusedByPID[app.pid] = element
        watcher.start()

        let newSentence = "Wczoraj poszedłem do sklepu."
        let newFull = (original as NSString).replacingCharacters(in: sentenceRange, with: newSentence)
        let replacement = TextReplacement(
            fieldID: "\(app.pid):\(element.elementHash)",
            appBundleID: app.bundleID ?? "",
            expectedText: original,
            expectedSelection: selection,
            expectedSentence: "Wczoraj poszłem do sklepu.",
            sentenceRange: sentenceRange,
            newText: newFull,
            selection: NSRange(location: sentenceRange.location + (newSentence as NSString).length, length: 0)
        )

        #expect(watcher.replaceFocusedText(replacement) == false)
        #expect(element.value == original)
        #expect(element.selectedTextCalls == [newSentence])
        #expect(element.setValueCalls.isEmpty)
        #expect(element.selection == selection)
    }

    @Test("Plain-text Lexical edits paste through the transient fallback and restore the clipboard")
    func plainTextLexicalPasteFallbackApplies() {
        let pasteboard = FakeScopedPasteboard(initialString: "original clipboard")
        let (watcher, workspace, ax, observation) = makeFakeWatcher(pasteboard: pasteboard)
        let app = AXAppIdentity(pid: 7028, bundleID: "com.apple.Safari")
        let original = "Please fix teh typo."
        let suggested = "Please fix the typo."
        let length = (original as NSString).length
        let selection = NSRange(location: length, length: 0)
        let element = FakeAXElement(id: "lexical-plain-text", value: original, selection: selection)
        element.setSelectedTextIgnoresWrite = true
        element.setValueIgnoresWrite = true
        workspace.frontmost = app
        ax.focusedByPID[app.pid] = element
        ax.onFieldMutated = { mutated, notification in
            observation.triggerElement(mutated, notification)
        }
        ax.installLexicalMenuHandlers(pasteboard: pasteboard)
        var changes: [FieldSnapshot] = []
        watcher.onFieldChanged = { changes.append($0) }
        watcher.start()

        let edits = TextDiff.edits(original: original, suggestion: suggested)
        #expect(edits.count == 1)
        let replacement = TextReplacement(
            fieldID: "\(app.pid):\(element.elementHash)",
            appBundleID: app.bundleID ?? "",
            expectedText: original,
            expectedSelection: selection,
            expectedSentence: original,
            sentenceRange: NSRange(location: 0, length: length),
            newText: suggested,
            selection: NSRange(location: (suggested as NSString).length, length: 0),
            edits: edits
        )

        #expect(watcher.replaceFocusedText(replacement))
        #expect(element.value == suggested)
        #expect(element.setValueCalls.isEmpty)
        #expect(element.selectedTextCalls == ["the"])
        #expect(ax.performPasteMenuActionCalls == [app.pid])
        #expect(ax.performDeleteMenuActionCalls.isEmpty)
        #expect(pasteboard.snapshotCount == 1)
        #expect(pasteboard.transientWrites == ["the"])
        #expect(pasteboard.restoreCount == 1)
        #expect(pasteboard.currentString == "original clipboard")
        #expect(changes.isEmpty)
        #expect(element.selection == NSRange(location: (suggested as NSString).length, length: 0))
    }

    @Test("Lexical inline-pill edits align the +1 selection and paste through the transient fallback")
    func lexicalInlinePillPasteFallbackApplies() {
        let pasteboard = FakeScopedPasteboard(initialString: "original clipboard")
        let (watcher, workspace, ax, observation) = makeFakeWatcher(pasteboard: pasteboard)
        let app = AXAppIdentity(pid: 7021, bundleID: "com.apple.Safari")
        let pill = "t3-pstack:correct"
        let original = "\(pill) Let us rething the plan."
        let suggested = "\(pill) Let us rethink the plan."
        let originalLength = (original as NSString).length
        let selection = NSRange(location: originalLength, length: 0)
        let element = FakeAXElement(id: "lexical-inline-pill", value: original, selection: selection)
        element.selectionOffsetDelta = 1
        element.setSelectedTextIgnoresWrite = true
        element.setValueIgnoresWrite = true
        workspace.frontmost = app
        ax.focusedByPID[app.pid] = element
        ax.onFieldMutated = { mutated, notification in
            observation.triggerElement(mutated, notification)
        }
        ax.installLexicalMenuHandlers(pasteboard: pasteboard)
        var changes: [FieldSnapshot] = []
        watcher.onFieldChanged = { changes.append($0) }
        watcher.start()

        let editRange = (original as NSString).range(of: "rething")
        let edits = [
            SelectiveEdit(
                id: 0,
                originalRange: editRange,
                originalText: "rething",
                replacement: "rethink"
            )
        ]
        let suggestedLength = (suggested as NSString).length
        let replacement = TextReplacement(
            fieldID: "\(app.pid):\(element.elementHash)",
            appBundleID: app.bundleID ?? "",
            expectedText: original,
            expectedSelection: selection,
            expectedSentence: original,
            sentenceRange: NSRange(location: 0, length: originalLength),
            newText: suggested,
            selection: NSRange(location: suggestedLength, length: 0),
            edits: edits
        )

        #expect(watcher.replaceFocusedText(replacement))
        #expect(element.value == suggested)
        #expect(element.value.hasPrefix("\(pill) Let us rethink"))
        #expect(element.setValueCalls.isEmpty)
        #expect(element.selectedTextCalls == ["rethink"])
        #expect(ax.performPasteMenuActionCalls == [app.pid])
        #expect(ax.performDeleteMenuActionCalls.isEmpty)
        #expect(pasteboard.snapshotCount == 1)
        #expect(pasteboard.transientWrites == ["rethink"])
        #expect(pasteboard.restoreCount == 1)
        #expect(pasteboard.currentString == "original clipboard")
        #expect(changes.isEmpty)
        #expect(element.selection == NSRange(location: suggestedLength - 1, length: 0))
    }

    @Test("Lexical pure deletion uses Edit Delete without touching the clipboard")
    func lexicalPureDeletionUsesDeleteMenuWithoutClipboard() {
        let pasteboard = FakeScopedPasteboard(initialString: "original clipboard")
        let (watcher, workspace, ax, observation) = makeFakeWatcher(pasteboard: pasteboard)
        let app = AXAppIdentity(pid: 7022, bundleID: "com.apple.Safari")
        let original = "This is very good."
        let suggested = "This is good."
        let length = (original as NSString).length
        let selection = NSRange(location: length, length: 0)
        let element = FakeAXElement(id: "lexical-delete", value: original, selection: selection)
        element.setSelectedTextIgnoresWrite = true
        element.setValueIgnoresWrite = true
        workspace.frontmost = app
        ax.focusedByPID[app.pid] = element
        ax.onFieldMutated = { mutated, notification in
            observation.triggerElement(mutated, notification)
        }
        ax.installLexicalMenuHandlers(pasteboard: pasteboard)
        watcher.start()

        let deleteRange = (original as NSString).range(of: "very ")
        let edits = [
            SelectiveEdit(
                id: 0,
                originalRange: deleteRange,
                originalText: "very ",
                replacement: ""
            )
        ]
        let suggestedLength = (suggested as NSString).length
        let replacement = TextReplacement(
            fieldID: "\(app.pid):\(element.elementHash)",
            appBundleID: app.bundleID ?? "",
            expectedText: original,
            expectedSelection: selection,
            expectedSentence: original,
            sentenceRange: NSRange(location: 0, length: length),
            newText: suggested,
            selection: NSRange(location: suggestedLength, length: 0),
            edits: edits
        )

        #expect(watcher.replaceFocusedText(replacement))
        #expect(element.value == suggested)
        #expect(element.setValueCalls.isEmpty)
        #expect(element.selectedTextCalls == [""])
        #expect(ax.performDeleteMenuActionCalls == [app.pid])
        #expect(ax.performPasteMenuActionCalls.isEmpty)
        #expect(pasteboard.snapshotCount == 0)
        #expect(pasteboard.transientWrites.isEmpty)
        #expect(pasteboard.restoreCount == 0)
        #expect(pasteboard.currentString == "original clipboard")
        #expect(element.selection == NSRange(location: suggestedLength, length: 0))
    }

    @Test("Lexical multi-edit apply snapshots the clipboard once and restores it once")
    func lexicalMultiEditSnapshotsAndRestoresOnce() {
        let pasteboard = FakeScopedPasteboard(initialString: "original clipboard")
        let (watcher, workspace, ax, observation) = makeFakeWatcher(pasteboard: pasteboard)
        let app = AXAppIdentity(pid: 7023, bundleID: "com.apple.Safari")
        let original = "First line with a tpyo.\n\nSecond line has anothr error."
        let suggested = "First line with a typo.\n\nSecond line has another error."
        let length = (original as NSString).length
        let selection = NSRange(location: length, length: 0)
        let element = FakeAXElement(id: "lexical-multi-edit", value: original, selection: selection)
        element.setSelectedTextIgnoresWrite = true
        element.setValueIgnoresWrite = true
        workspace.frontmost = app
        ax.focusedByPID[app.pid] = element
        ax.onFieldMutated = { mutated, notification in
            observation.triggerElement(mutated, notification)
        }
        ax.installLexicalMenuHandlers(pasteboard: pasteboard)
        var changes: [FieldSnapshot] = []
        watcher.onFieldChanged = { changes.append($0) }
        watcher.start()

        let edits = TextDiff.edits(original: original, suggestion: suggested)
        #expect(edits.count == 2)
        let replacement = TextReplacement(
            fieldID: "\(app.pid):\(element.elementHash)",
            appBundleID: app.bundleID ?? "",
            expectedText: original,
            expectedSelection: selection,
            expectedSentence: original,
            sentenceRange: NSRange(location: 0, length: length),
            newText: suggested,
            selection: NSRange(location: (suggested as NSString).length, length: 0),
            edits: edits
        )

        #expect(watcher.replaceFocusedText(replacement))
        #expect(element.value == suggested)
        #expect(element.setValueCalls.isEmpty)
        #expect(element.selectedTextCalls == ["another", "typo"])
        #expect(ax.performPasteMenuActionCalls == [app.pid, app.pid])
        #expect(pasteboard.snapshotCount == 1)
        #expect(pasteboard.transientWrites == ["another", "typo"])
        #expect(pasteboard.restoreCount == 1)
        #expect(pasteboard.currentString == "original clipboard")
        #expect(element.selection == NSRange(location: (suggested as NSString).length, length: 0))
        #expect(changes.isEmpty)
    }

    @Test("Unalignable selection never touches the clipboard or Edit menu actions")
    func unalignableSelectionNeverTouchesPasteboardOrMenus() {
        let pasteboard = FakeScopedPasteboard(initialString: "original clipboard")
        let (watcher, workspace, ax, observation) = makeFakeWatcher(pasteboard: pasteboard)
        let app = AXAppIdentity(pid: 7024, bundleID: "com.apple.Safari")
        let original = "First line with a tpyo.\n\nSecond line has anothr error."
        let suggested = "First line with a typo.\n\nSecond line has another error."
        let length = (original as NSString).length
        let selection = NSRange(location: 4, length: 0)
        let element = FakeAXElement(id: "lexical-unalignable", value: original, selection: selection)
        element.selectedTextOverride = "garbage not in the field"
        element.setSelectedTextIgnoresWrite = true
        element.setValueIgnoresWrite = true
        workspace.frontmost = app
        ax.focusedByPID[app.pid] = element
        ax.onFieldMutated = { mutated, notification in
            observation.triggerElement(mutated, notification)
        }
        ax.installLexicalMenuHandlers(pasteboard: pasteboard)
        watcher.start()

        let edits = TextDiff.edits(original: original, suggestion: suggested)
        let replacement = TextReplacement(
            fieldID: "\(app.pid):\(element.elementHash)",
            appBundleID: app.bundleID ?? "",
            expectedText: original,
            expectedSelection: selection,
            expectedSentence: original,
            sentenceRange: NSRange(location: 0, length: length),
            newText: suggested,
            selection: NSRange(location: (suggested as NSString).length, length: 0),
            edits: edits
        )

        #expect(watcher.replaceFocusedText(replacement) == false)
        #expect(element.value == original)
        #expect(element.selectedTextCalls.isEmpty)
        #expect(element.selection == selection)
        #expect(ax.performPasteMenuActionCalls.isEmpty)
        #expect(ax.performDeleteMenuActionCalls.isEmpty)
        #expect(pasteboard.snapshotCount == 0)
        #expect(pasteboard.transientWrites.isEmpty)
        #expect(pasteboard.restoreCount == 0)
        #expect(pasteboard.currentString == "original clipboard")
    }

    @Test("Failed paste menu action restores clipboard and expected selection")
    func pasteFallbackFailureRestoresClipboardAndSelection() {
        assertPasteFallbackFailure(handler: { _ in false })
    }

    @Test("No-op paste menu action restores clipboard and expected selection")
    func pasteFallbackNoOpRestoresClipboardAndSelection() {
        assertPasteFallbackFailure(handler: { _ in true })
    }

    @Test("Lexical sentence fallback pastes the verified sentence and restores the clipboard")
    func lexicalSentenceFallbackPastesAndRestoresClipboard() {
        let pasteboard = FakeScopedPasteboard(initialString: "original clipboard")
        let (watcher, workspace, ax, observation) = makeFakeWatcher(pasteboard: pasteboard)
        let app = AXAppIdentity(pid: 7027, bundleID: "com.apple.Safari")
        let original = "Pierwsze zdanie. Wczoraj poszłem do sklepu. Ostatnie zdanie."
        let sentenceRange = (original as NSString).range(of: "Wczoraj poszłem do sklepu.")
        let selection = NSRange(location: sentenceRange.location + sentenceRange.length, length: 0)
        let element = FakeAXElement(
            id: "lexical-sentence-fallback",
            value: original,
            selection: selection
        )
        element.setSelectedTextIgnoresWrite = true
        element.setValueIgnoresWrite = true
        workspace.frontmost = app
        ax.focusedByPID[app.pid] = element
        ax.onFieldMutated = { mutated, notification in
            observation.triggerElement(mutated, notification)
        }
        ax.installLexicalMenuHandlers(pasteboard: pasteboard)
        var changes: [FieldSnapshot] = []
        watcher.onFieldChanged = { changes.append($0) }
        watcher.start()

        let newSentence = "Wczoraj poszedłem do sklepu."
        let newFull = (original as NSString).replacingCharacters(
            in: sentenceRange,
            with: newSentence
        )
        let newSelection = NSRange(
            location: sentenceRange.location + (newSentence as NSString).length,
            length: 0
        )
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
        #expect(element.value == newFull)
        #expect(element.setValueCalls.isEmpty)
        #expect(element.selectedTextCalls == [newSentence])
        #expect(ax.performPasteMenuActionCalls == [app.pid])
        #expect(ax.performDeleteMenuActionCalls.isEmpty)
        #expect(pasteboard.snapshotCount == 1)
        #expect(pasteboard.transientWrites == [newSentence])
        #expect(pasteboard.restoreCount == 1)
        #expect(pasteboard.currentString == "original clipboard")
        #expect(element.selection == newSelection)
        #expect(changes.isEmpty)
    }

    @Test("Normal AX apply never touches the clipboard or Edit menu actions")
    func normalAXApplyNeverUsesPasteboardOrMenus() {
        let pasteboard = FakeScopedPasteboard(initialString: "original clipboard")
        let (watcher, workspace, ax, observation) = makeFakeWatcher(pasteboard: pasteboard)
        let app = AXAppIdentity(pid: 7026, bundleID: "com.apple.TextEdit")
        let original = "Please fix teh typo."
        let suggested = "Please fix the typo."
        let length = (original as NSString).length
        let selection = NSRange(location: length, length: 0)
        let element = FakeAXElement(id: "native-ax-field", value: original, selection: selection)
        workspace.frontmost = app
        ax.focusedByPID[app.pid] = element
        ax.onFieldMutated = { mutated, notification in
            observation.triggerElement(mutated, notification)
        }
        watcher.start()

        let edits = TextDiff.edits(original: original, suggestion: suggested)
        #expect(edits.count == 1)
        let replacement = TextReplacement(
            fieldID: "\(app.pid):\(element.elementHash)",
            appBundleID: app.bundleID ?? "",
            expectedText: original,
            expectedSelection: selection,
            expectedSentence: original,
            sentenceRange: NSRange(location: 0, length: length),
            newText: suggested,
            selection: NSRange(location: (suggested as NSString).length, length: 0),
            edits: edits
        )

        #expect(watcher.replaceFocusedText(replacement))
        #expect(element.value == suggested)
        #expect(element.setValueCalls.isEmpty)
        #expect(element.selectedTextCalls == ["the"])
        #expect(ax.performPasteMenuActionCalls.isEmpty)
        #expect(ax.performDeleteMenuActionCalls.isEmpty)
        #expect(pasteboard.snapshotCount == 0)
        #expect(pasteboard.transientWrites.isEmpty)
        #expect(pasteboard.restoreCount == 0)
        #expect(pasteboard.currentString == "original clipboard")
    }

    private func assertPasteFallbackFailure(handler: @escaping (pid_t) -> Bool) {
        let pasteboard = FakeScopedPasteboard(initialString: "original clipboard")
        let (watcher, workspace, ax, observation) = makeFakeWatcher(pasteboard: pasteboard)
        let app = AXAppIdentity(pid: 7025, bundleID: "com.apple.Safari")
        let original = "Please fix teh typo."
        let suggested = "Please fix the typo."
        let length = (original as NSString).length
        let selection = NSRange(location: length, length: 0)
        let element = FakeAXElement(id: "lexical-paste-failure", value: original, selection: selection)
        element.setSelectedTextIgnoresWrite = true
        element.setValueIgnoresWrite = true
        workspace.frontmost = app
        ax.focusedByPID[app.pid] = element
        ax.onFieldMutated = { mutated, notification in
            observation.triggerElement(mutated, notification)
        }
        ax.pasteMenuHandler = handler
        watcher.start()

        let edits = TextDiff.edits(original: original, suggestion: suggested)
        #expect(edits.count == 1)
        let replacement = TextReplacement(
            fieldID: "\(app.pid):\(element.elementHash)",
            appBundleID: app.bundleID ?? "",
            expectedText: original,
            expectedSelection: selection,
            expectedSentence: original,
            sentenceRange: NSRange(location: 0, length: length),
            newText: suggested,
            selection: NSRange(location: (suggested as NSString).length, length: 0),
            edits: edits
        )

        #expect(watcher.replaceFocusedText(replacement) == false)
        #expect(element.value == original)
        #expect(element.selection == selection)
        #expect(ax.performPasteMenuActionCalls == [app.pid])
        #expect(ax.performDeleteMenuActionCalls.isEmpty)
        #expect(pasteboard.snapshotCount == 1)
        #expect(pasteboard.transientWrites == ["the"])
        #expect(pasteboard.restoreCount == 1)
        #expect(pasteboard.currentString == "original clipboard")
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

    @Test("Coordinator forwards selective edits so multiline web-editor accepts preserve blank lines")
    func coordinatorForwardsSelectiveEdits() async throws {
        let (watcher, workspace, ax, observation) = makeFakeWatcher()
        let app = AXAppIdentity(pid: 8010, bundleID: "com.apple.Safari")
        let original = "Intro paragraph.\n\nTo jest gotowe zdanie. Lubie kawe.\n\nOutro paragraph."
        let suggested = "Intro paragraph.\n\nTo jest gotowe zdanie. Lubię kawę.\n\nOutro paragraph."
        let target = "To jest gotowe zdanie. Lubie kawe."
        let correctedTarget = "To jest gotowe zdanie. Lubię kawę."
        let targetRange = (original as NSString).range(of: target)
        let selection = NSRange(location: targetRange.location + targetRange.length, length: 0)
        let expectedSelection = NSRange(
            location: targetRange.location + (correctedTarget as NSString).length,
            length: 0
        )
        let element = FakeAXElement(id: "multiline-web-field", value: original, selection: selection)
        element.setValueIgnoresWrite = true
        workspace.frontmost = app
        ax.focusedByPID[app.pid] = element
        ax.onFieldMutated = { mutated, notification in
            observation.triggerElement(mutated, notification)
        }

        let surface = AXTextSurface(watcher: watcher)
        let history = try HistoryStore(path: ":memory:")
        let client = RecordingSuggestionClient { text in
            if text == target {
                return SuggestionPayload(
                    suggestion: correctedTarget,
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
        coordinator.triggerCheck()
        #expect(await waitUntil { coordinator.currentSuggestion != nil })
        #expect(client.requests == [target])
        let suggestion = try #require(coordinator.currentSuggestion)
        #expect(suggestion.edits.count == 2)

        coordinator.acceptSuggestion()
        #expect(coordinator.phase == .idle)
        #expect(element.value == suggested)
        #expect(element.setValueCalls.isEmpty)
        #expect(element.selectedTextCalls == ["kawę", "Lubię"])
        #expect(element.value.components(separatedBy: "\n\n").count == 3)
        #expect(element.selection == expectedSelection)
        let records = try history.fetchCorrections()
        #expect(records.count == 1)
        #expect(records[0].suggestion == correctedTarget)
    }
}
