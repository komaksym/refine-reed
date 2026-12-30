import Foundation
import Testing

@testable import ReedCore

@Suite("Watcher state machine")
struct WatcherStateMachineTests {
    private func snapshot(
        _ text: String,
        selection: NSRange? = nil,
        fieldID: String = "field-a",
        app: String = "com.example.Writer"
    ) -> FieldSnapshot {
        FieldSnapshot(
            fieldID: fieldID,
            appBundleID: app,
            text: text,
            selection: selection ?? NSRange(location: text.utf16.count, length: 0)
        )
    }

    private func makeSuggestion(
        _ machine: inout WatcherStateMachine,
        text: String = "Wczoraj poszłem do sklepu.",
        suggested: String = "Wczoraj poszedłem do sklepu.",
        explanation: String = "Poprawna forma czasu przeszłego.",
        category: MistakeCategory? = .inflection,
        selection: NSRange? = nil
    ) -> FieldSnapshot {
        let snap = snapshot(text, selection: selection)
        _ = machine.handle(.fieldChanged(snap))
        _ = machine.handle(.debounceElapsed(revision: machine.revision))
        _ = machine.handle(
            .reply(
                revision: machine.revision,
                selection: snap.selection,
                outcome: .suggestion(
                    SuggestionPayload(suggestion: suggested, explanation: explanation, category: category)
                )
            )
        )
        return snap
    }

    private func containsApply(_ effects: [WatcherEffect]) -> AppliedSuggestion? {
        for effect in effects {
            if case .apply(let applied) = effect { return applied }
        }
        return nil
    }

    @Test("Typed phase sequence runs idle to debouncing to checking to suggesting")
    func typedTransitions() {
        var machine = WatcherStateMachine()
        #expect(machine.phase == .idle)

        let snap = snapshot("Wczoraj poszłem do sklepu.")
        let debounceEffects = machine.handle(.fieldChanged(snap))
        #expect(machine.phase == .debouncing)
        #expect(machine.revision == 1)
        #expect(debounceEffects.contains(.scheduleDebounce(revision: 1, snapshot: snap)))
        #expect(debounceEffects.contains(.cancelPending))

        let checkEffects = machine.handle(.debounceElapsed(revision: 1))
        #expect(machine.phase == .checking)
        #expect(checkEffects == [.requestSuggestion(revision: 1, snapshot: snap)])

        let replyEffects = machine.handle(
            .reply(
                revision: 1,
                selection: snap.selection,
                outcome: .suggestion(
                    SuggestionPayload(
                        suggestion: "Wczoraj poszedłem do sklepu.",
                        explanation: "Poprawna forma.",
                        category: .inflection
                    )
                )
            )
        )
        #expect(replyEffects.isEmpty)
        guard case .suggesting(let suggestion) = machine.phase else {
            Issue.record("Expected suggesting phase")
            return
        }
        #expect(suggestion.original == "Wczoraj poszłem do sklepu.")
        #expect(suggestion.suggested == "Wczoraj poszedłem do sklepu.")
        #expect(suggestion.category == .inflection)
        #expect(suggestion.explanation == "Poprawna forma.")
        #expect(suggestion.edits.count == 1)

        let dismissEffects = machine.handle(.dismissed)
        #expect(machine.phase == .idle)
        #expect(dismissEffects.contains(.cancelPending))
    }

    @Test("Local gate keeps Ukrainian, short English labels, code, and disabled languages idle")
    func gateSuppressesWithoutScheduling() {
        let suppressed = [
            "Save changes",
            "Це українське речення для перевірки.",
            "let value = 42",
        ]
        for text in suppressed {
            var machine = WatcherStateMachine()
            let effects = machine.handle(.fieldChanged(snapshot(text)))
            #expect(machine.phase == .idle, "Should stay idle for \(text)")
            for effect in effects {
                if case .scheduleDebounce = effect {
                    Issue.record("Unexpected debounce for suppressed text: \(text)")
                }
            }
        }

        var polishOnly = WatcherStateMachine(languageMode: .polishOnly)
        #expect(polishOnly.handle(.fieldChanged(snapshot("This is pure English text."))) == [.cancelPending])
        #expect(polishOnly.phase == .idle)

        var englishOnly = WatcherStateMachine(languageMode: .englishOnly)
        #expect(englishOnly.handle(.fieldChanged(snapshot("Wczoraj poszłem do sklepu."))) == [.cancelPending])
        #expect(englishOnly.phase == .idle)

        var auto = WatcherStateMachine(languageMode: .auto)
        let effects = auto.handle(.fieldChanged(snapshot("This is pure English text.")))
        #expect(auto.phase == .debouncing)
        #expect(auto.active?.language == .english)
        #expect(
            effects.contains {
                if case .scheduleDebounce(_, let snap) = $0 { return snap.language == .english }
                return false
            }
        )
    }

    @Test("Stale replies are rejected after newer input")
    func staleReplyRejected() {
        var machine = WatcherStateMachine()
        let first = snapshot("Lubie kawe")
        _ = machine.handle(.fieldChanged(first))
        _ = machine.handle(.debounceElapsed(revision: 1))
        #expect(machine.phase == .checking)

        let second = snapshot("Lubie kawe i herbate")
        _ = machine.handle(.fieldChanged(second))
        #expect(machine.phase == .debouncing)
        #expect(machine.revision == 2)

        let staleEffects = machine.handle(
            .reply(
                revision: 1,
                selection: first.selection,
                outcome: .suggestion(
                    SuggestionPayload(suggestion: "Lubię kawę", explanation: "x", category: .spelling)
                )
            )
        )
        #expect(staleEffects.isEmpty)
        #expect(machine.phase == .debouncing)
        #expect(machine.active?.text == second.text)

        #expect(machine.handle(.debounceElapsed(revision: 1)).isEmpty)
        #expect(machine.phase == .debouncing)

        _ = machine.handle(.debounceElapsed(revision: 2))
        #expect(machine.phase == .checking)
        _ = machine.handle(
            .reply(
                revision: 2,
                selection: second.selection,
                outcome: .suggestion(
                    SuggestionPayload(
                        suggestion: "Lubię kawę i herbatę",
                        explanation: "Poprawiono.",
                        category: .spelling
                    )
                )
            )
        )
        guard case .suggesting(let suggestion) = machine.phase else {
            Issue.record("Expected fresh suggestion")
            return
        }
        #expect(suggestion.original == "Lubie kawe i herbate")
        #expect(suggestion.suggested == "Lubię kawę i herbatę")
    }

    @Test("Selection change invalidates pending check and visible suggestion")
    func selectionChangeInvalidates() {
        var machine = WatcherStateMachine()
        let snap = snapshot("Lubie kawe")
        _ = machine.handle(.fieldChanged(snap))
        _ = machine.handle(.debounceElapsed(revision: 1))

        let changed = machine.handle(.selectionChanged(NSRange(location: 2, length: 0)))
        #expect(changed.contains(.cancelPending))
        #expect(machine.phase == .idle)
        #expect(machine.revision == 2)

        let stale = machine.handle(
            .reply(
                revision: 1,
                selection: snap.selection,
                outcome: .suggestion(SuggestionPayload(suggestion: "Lubię kawę", explanation: "x", category: .spelling))
            )
        )
        #expect(stale.isEmpty)
        #expect(machine.phase == .idle)

        var machine2 = WatcherStateMachine()
        _ = makeSuggestion(&machine2, text: "Lubie kawe", suggested: "Lubię kawę", category: .spelling)
        #expect(machine2.phase.suggestion != nil)
        let dismissed = machine2.handle(.selectionChanged(NSRange(location: 1, length: 0)))
        #expect(dismissed.contains(.cancelPending))
        #expect(machine2.phase == .idle)
    }

    @Test("Apply is rejected when live text, field, or selection changed")
    func applyRejectsChangedContext() {
        var machine = WatcherStateMachine()
        let snap = makeSuggestion(&machine)
        #expect(machine.phase.suggestion?.selection == snap.selection)

        let wrongSelection = machine.handle(
            .applyRequested(
                editIDs: nil,
                liveFieldID: snap.fieldID,
                liveText: snap.text,
                liveSelection: NSRange(location: 3, length: 0)
            )
        )
        #expect(containsApply(wrongSelection) == nil)
        #expect(machine.phase == .idle)

        var machine2 = WatcherStateMachine()
        let snap2 = makeSuggestion(&machine2)
        let wrongText = machine2.handle(
            .applyRequested(
                editIDs: nil,
                liveFieldID: snap2.fieldID,
                liveText: "Wczoraj poszłem do domu.",
                liveSelection: snap2.selection
            )
        )
        #expect(containsApply(wrongText) == nil)
        #expect(machine2.phase == .idle)

        var machine3 = WatcherStateMachine()
        let snap3 = makeSuggestion(&machine3)
        let wrongField = machine3.handle(
            .applyRequested(
                editIDs: nil,
                liveFieldID: "other-field",
                liveText: snap3.text,
                liveSelection: snap3.selection
            )
        )
        #expect(containsApply(wrongField) == nil)
        #expect(machine3.phase == .idle)
    }

    @Test("Selective apply uses only enabled edits and maps caret")
    func selectiveApply() {
        var machine = WatcherStateMachine()
        let snap = makeSuggestion(
            &machine,
            text: "Lubie kawe",
            suggested: "Lubię kawę",
            explanation: "Diakrytyki.",
            category: .spelling
        )
        #expect(machine.phase.suggestion?.edits.count == 2)

        let effects = machine.handle(
            .applyRequested(
                editIDs: [0],
                liveFieldID: snap.fieldID,
                liveText: snap.text,
                liveSelection: snap.selection
            )
        )
        guard let applied = containsApply(effects) else {
            Issue.record("Expected apply effect")
            return
        }
        #expect(applied.newText == "Lubię kawe")
        #expect(applied.edits.map(\.id) == [0])
        #expect(applied.selection == NSRange(location: 10, length: 0))
        #expect(machine.phase == .idle)
    }

    @Test("Partial selective apply recomputes category; full apply keeps model category")
    func partialApplyRecomputesCategory() {
        let original = "Dobrze , Lubie kawe"
        let suggested = "Dobrze, Lubię kawę"

        var machine = WatcherStateMachine()
        let snap = makeSuggestion(
            &machine,
            text: original,
            suggested: suggested,
            explanation: "Mieszane poprawki.",
            category: .loanword
        )
        guard let suggestion = machine.phase.suggestion else {
            Issue.record("Expected suggestion")
            return
        }
        #expect(suggestion.category == .loanword)
        #expect(suggestion.edits.count == 3)
        guard let spacingEdit = suggestion.edits.first(where: { $0.originalText == " " && $0.replacement.isEmpty }),
            let spellingEdit = suggestion.edits.first(where: {
                $0.originalText == "Lubie" && $0.replacement == "Lubię"
            })
        else {
            Issue.record("Expected separate punctuation and spelling edits")
            return
        }

        let spellingEffects = machine.handle(
            .applyRequested(
                editIDs: [spellingEdit.id],
                liveFieldID: snap.fieldID,
                liveText: snap.text,
                liveSelection: snap.selection
            )
        )
        guard let spellingApplied = containsApply(spellingEffects) else {
            Issue.record("Expected spelling apply")
            return
        }
        #expect(spellingApplied.newText == "Dobrze , Lubię kawe")
        #expect(spellingApplied.edits.map(\.id) == [spellingEdit.id])
        #expect(spellingApplied.category == .spelling)

        var punctuationMachine = WatcherStateMachine()
        let punctuationSnap = makeSuggestion(
            &punctuationMachine,
            text: original,
            suggested: suggested,
            explanation: "Mieszane poprawki.",
            category: .loanword
        )
        let punctuationEffects = punctuationMachine.handle(
            .applyRequested(
                editIDs: [spacingEdit.id],
                liveFieldID: punctuationSnap.fieldID,
                liveText: punctuationSnap.text,
                liveSelection: punctuationSnap.selection
            )
        )
        guard let punctuationApplied = containsApply(punctuationEffects) else {
            Issue.record("Expected punctuation apply")
            return
        }
        #expect(punctuationApplied.newText == "Dobrze, Lubie kawe")
        #expect(punctuationApplied.category == .punctuation)

        var fullMachine = WatcherStateMachine()
        let fullSnap = makeSuggestion(
            &fullMachine,
            text: original,
            suggested: suggested,
            explanation: "Mieszane poprawki.",
            category: .loanword
        )
        let fullEffects = fullMachine.handle(
            .applyRequested(
                editIDs: nil,
                liveFieldID: fullSnap.fieldID,
                liveText: fullSnap.text,
                liveSelection: fullSnap.selection
            )
        )
        guard let fullApplied = containsApply(fullEffects) else {
            Issue.record("Expected full apply")
            return
        }
        #expect(fullApplied.newText == suggested)
        #expect(fullApplied.edits.count == 3)
        #expect(fullApplied.category == .loanword)

        var explicitFullMachine = WatcherStateMachine()
        let explicitSnap = makeSuggestion(
            &explicitFullMachine,
            text: original,
            suggested: suggested,
            explanation: "Mieszane poprawki.",
            category: .loanword
        )
        guard let explicitSuggestion = explicitFullMachine.phase.suggestion else {
            Issue.record("Expected suggestion")
            return
        }
        let explicitEffects = explicitFullMachine.handle(
            .applyRequested(
                editIDs: Set(explicitSuggestion.edits.map(\.id)),
                liveFieldID: explicitSnap.fieldID,
                liveText: explicitSnap.text,
                liveSelection: explicitSnap.selection
            )
        )
        #expect(containsApply(explicitEffects)?.category == .loanword)
    }

    @Test("Empty edit selection does not apply")
    func emptySelectionDoesNotApply() {
        var machine = WatcherStateMachine()
        let snap = makeSuggestion(&machine)
        let effects = machine.handle(
            .applyRequested(
                editIDs: [],
                liveFieldID: snap.fieldID,
                liveText: snap.text,
                liveSelection: snap.selection
            )
        )
        #expect(effects.isEmpty)
        #expect(machine.phase.suggestion != nil)
    }

    @Test("Applied echo is suppressed and new typing resumes")
    func appliedEchoSuppressed() {
        var machine = WatcherStateMachine()
        let snap = makeSuggestion(&machine)
        let effects = machine.handle(
            .applyRequested(
                editIDs: nil,
                liveFieldID: snap.fieldID,
                liveText: snap.text,
                liveSelection: snap.selection
            )
        )
        guard let applied = containsApply(effects) else {
            Issue.record("Expected apply effect")
            return
        }
        _ = machine.handle(.applied(newText: applied.newText, newSelection: applied.selection))
        #expect(machine.phase == .idle)

        let echo = snapshot(
            applied.newText,
            selection: applied.selection
        )
        let revisionBefore = machine.revision
        let echoEffects = machine.handle(.fieldChanged(echo))
        #expect(echoEffects.isEmpty)
        #expect(machine.phase == .idle)
        #expect(machine.revision == revisionBefore)

        let typed = snapshot(
            applied.newText + " Dalej",
            selection: NSRange(location: (applied.newText + " Dalej").utf16.count, length: 0))
        let typedEffects = machine.handle(.fieldChanged(typed))
        #expect(machine.phase == .debouncing)
        #expect(
            typedEffects.contains {
                if case .scheduleDebounce = $0 { return true }
                return false
            })
    }

    @Test("Failure and unchanged replies resolve to error and idle")
    func failureAndUnchanged() {
        var machine = WatcherStateMachine()
        let snap = snapshot("Wczoraj poszłem do sklepu.")
        _ = machine.handle(.fieldChanged(snap))
        _ = machine.handle(.debounceElapsed(revision: 1))
        _ = machine.handle(.reply(revision: 1, selection: snap.selection, outcome: .unchanged))
        #expect(machine.phase == .idle)

        var machine2 = WatcherStateMachine()
        let snap2 = snapshot("Wczoraj poszłem do sklepu.")
        _ = machine2.handle(.fieldChanged(snap2))
        _ = machine2.handle(.debounceElapsed(revision: 1))
        _ = machine2.handle(
            .reply(revision: 1, selection: snap2.selection, outcome: .failure(.rateLimited(retryAfter: 12)))
        )
        #expect(machine2.phase == .error(.rateLimited(retryAfter: 12)))
        let dismissed = machine2.handle(.errorDismissed)
        #expect(machine2.phase == .idle)
        #expect(dismissed.contains(.cancelPending))
    }

    @Test("Unchanged suggestion text stays idle")
    func unchangedSuggestionStaysIdle() {
        var machine = WatcherStateMachine()
        let snap = snapshot("To jest poprawne zdanie.")
        _ = machine.handle(.fieldChanged(snap))
        _ = machine.handle(.debounceElapsed(revision: 1))
        _ = machine.handle(
            .reply(
                revision: 1,
                selection: snap.selection,
                outcome: .suggestion(
                    SuggestionPayload(
                        suggestion: "To jest poprawne zdanie.", explanation: "Brak zmian.", category: .style)
                )
            )
        )
        #expect(machine.phase == .idle)
    }

    @Test("Focus loss clears active state and cancels work")
    func focusLossClears() {
        var machine = WatcherStateMachine()
        _ = machine.handle(.fieldChanged(snapshot("Lubie kawe")))
        #expect(machine.phase == .debouncing)
        let effects = machine.handle(.focusLost)
        #expect(effects.contains(.cancelPending))
        #expect(machine.phase == .idle)
        #expect(machine.active == nil)
    }

    @Test("Apply failure surfaces error")
    func applyFailureSurfacesError() {
        var machine = WatcherStateMachine()
        _ = makeSuggestion(&machine)
        _ = machine.handle(.applyFailed)
        #expect(machine.phase == .error(.applyFailed))
        #expect(machine.active == nil)
    }
}
