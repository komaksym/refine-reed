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
        _ = machine.handle(.checkRequested(snap))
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

    private func hasRequest(_ effects: [WatcherEffect]) -> Bool {
        effects.contains {
            if case .requestSuggestion = $0 { return true }
            return false
        }
    }

    @Test("Typing never schedules background checks or requests")
    func typingNeverSchedulesBackgroundWork() {
        var machine = WatcherStateMachine()
        #expect(machine.phase == .idle)

        let first = snapshot("Lubie kawe.")
        let firstEffects = machine.handle(.fieldChanged(first))
        #expect(machine.phase == .idle)
        #expect(firstEffects.isEmpty)
        #expect(!hasRequest(firstEffects))
        #expect(machine.active?.text == "Lubie kawe.")
        #expect(machine.revision == 1)

        let second = snapshot("Lubie kawe. Wczoraj poszłem do sklepu.")
        let secondEffects = machine.handle(.fieldChanged(second))
        #expect(machine.phase == .idle)
        #expect(secondEffects.isEmpty)
        #expect(!hasRequest(secondEffects))
        #expect(machine.active?.text == second.text)
        #expect(machine.revision == 2)
    }

    @Test("On-demand check runs the gate and enters checking with a request")
    func checkRequestedEntersChecking() {
        var machine = WatcherStateMachine()
        let snap = snapshot("Wczoraj poszłem do sklepu.")
        let effects = machine.handle(.checkRequested(snap))

        #expect(machine.phase == .checking)
        #expect(machine.lastSuppression == nil)
        let expected = snap.withSentenceRange(NSRange(location: 0, length: snap.text.utf16.count)).withLanguage(.polish)
        #expect(effects == [.cancelPending, .requestSuggestion(revision: 1, snapshot: expected)])
    }

    @Test("Language gate suppresses without scheduling any request")
    func gateSuppressesWithoutRequest() {
        let cases: [(text: String, mode: ProofreadingLanguageMode, reason: SuppressionReason)] = [
            ("", .auto, .empty),
            ("Hi", .auto, .tooShort),
            ("let value = 42", .auto, .code),
            ("Це українське речення для перевірки.", .auto, .pureUkrainian),
            ("This is pure English text.", .polishOnly, .languageDisabled),
            ("Wczoraj poszłem do sklepu.", .englishOnly, .languageDisabled),
        ]
        for (text, mode, reason) in cases {
            var machine = WatcherStateMachine(languageMode: mode)
            let snap = snapshot(text)
            let effects = machine.handle(.checkRequested(snap))
            #expect(machine.phase == .notice(reason), "Expected notice for \(text)")
            #expect(machine.lastSuppression == reason, "Expected \(reason) for \(text)")
            #expect(!hasRequest(effects), "Expected no request effects for \(text)")
            #expect(effects == [.scheduleNoticeDismiss(revision: machine.revision)])
        }

        var machine = WatcherStateMachine()
        let tooLong = String(repeating: "a", count: LanguageGate.maxCharacters + 1)
        let tooLongEffects = machine.handle(.checkRequested(snapshot(tooLong)))
        #expect(!hasRequest(tooLongEffects))
        #expect(tooLongEffects == [.scheduleNoticeDismiss(revision: machine.revision)])
        #expect(machine.lastSuppression == .tooLong)
        #expect(machine.phase == .notice(.tooLong))
    }

    @Test("Suppression notices expose clear copy, auto-dismiss, and dismiss on Esc")
    func suppressionNoticeLifecycle() {
        #expect(SuppressionReason.empty.noticeMessage == "Nothing to check")
        #expect(SuppressionReason.tooShort.noticeMessage == "Too short to check")
        #expect(SuppressionReason.tooLong.noticeMessage == "Too long to check")
        #expect(SuppressionReason.code.noticeMessage == "Skipped code")
        #expect(SuppressionReason.pureUkrainian.noticeMessage == "Unsupported language")
        #expect(SuppressionReason.languageDisabled.noticeMessage == "Language disabled")
        #expect(SuppressionReason.noSupportedLanguage.noticeMessage == "Unsupported language")

        var machine = WatcherStateMachine()
        let snap = snapshot("Hi")
        let effects = machine.handle(.checkRequested(snap))
        #expect(machine.phase == .notice(.tooShort))
        #expect(!hasRequest(effects))
        #expect(machine.handle(.noticeElapsed(revision: machine.revision + 1)).isEmpty)
        #expect(machine.phase == .notice(.tooShort))
        #expect(machine.handle(.noticeElapsed(revision: machine.revision)).isEmpty)
        #expect(machine.phase == .idle)

        let secondEffects = machine.handle(.checkRequested(snap))
        #expect(!hasRequest(secondEffects))
        #expect(machine.phase == .notice(.tooShort))
        let dismissEffects = machine.handle(.dismissed)
        #expect(dismissEffects == [.cancelPending])
        #expect(machine.phase == .idle)
    }

    @Test("Allowed English text marks the snapshot language")
    func allowedEnglishMarksLanguage() {
        var machine = WatcherStateMachine()
        let snap = snapshot("This is pure English text.")
        _ = machine.handle(.checkRequested(snap))
        #expect(machine.phase == .checking)
        #expect(machine.active?.language == .english)
    }

    @Test("Suggestion reply runs from checking to suggesting")
    func suggestionReplyEntersSuggesting() {
        var machine = WatcherStateMachine()
        let snap = snapshot("Wczoraj poszłem do sklepu.")
        _ = machine.handle(.checkRequested(snap))
        #expect(machine.phase == .checking)

        let replyEffects = machine.handle(
            .reply(
                revision: machine.revision,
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

    @Test("Unchanged reply enters clean and schedules auto-dismiss")
    func unchangedReplyEntersClean() {
        var machine = WatcherStateMachine()
        let snap = snapshot("Wczoraj poszłem do sklepu.")
        _ = machine.handle(.checkRequested(snap))
        let effects = machine.handle(.reply(revision: machine.revision, selection: snap.selection, outcome: .unchanged))
        #expect(machine.phase == .clean)
        #expect(effects == [.scheduleCleanDismiss(revision: machine.revision)])

        #expect(machine.handle(.cleanElapsed(revision: machine.revision + 99)).isEmpty)
        #expect(machine.phase == .clean)

        #expect(machine.handle(.cleanElapsed(revision: machine.revision)).isEmpty)
        #expect(machine.phase == .idle)
    }

    @Test("Identical suggestion text enters clean instead of suggesting")
    func identicalSuggestionEntersClean() {
        var machine = WatcherStateMachine()
        let snap = snapshot("To jest poprawne zdanie.")
        _ = machine.handle(.checkRequested(snap))
        let effects = machine.handle(
            .reply(
                revision: machine.revision,
                selection: snap.selection,
                outcome: .suggestion(
                    SuggestionPayload(
                        suggestion: "To jest poprawne zdanie.", explanation: "Brak zmian.", category: .style)
                )
            )
        )
        #expect(machine.phase == .clean)
        #expect(effects == [.scheduleCleanDismiss(revision: machine.revision)])
    }

    @Test("Stale replies are rejected after newer input")
    func staleReplyRejected() {
        var machine = WatcherStateMachine()
        let first = snapshot("Lubie kawe")
        _ = machine.handle(.fieldChanged(first))
        _ = machine.handle(.checkRequested(first))
        #expect(machine.phase == .checking)
        let firstRevision = machine.revision

        let second = snapshot("Lubie kawe i herbate")
        let editEffects = machine.handle(.fieldChanged(second))
        #expect(machine.phase == .idle)
        #expect(editEffects.contains(.cancelPending))
        #expect(machine.revision == firstRevision + 1)

        let staleEffects = machine.handle(
            .reply(
                revision: firstRevision,
                selection: first.selection,
                outcome: .suggestion(
                    SuggestionPayload(suggestion: "Lubię kawę", explanation: "x", category: .spelling)
                )
            )
        )
        #expect(staleEffects.isEmpty)
        #expect(machine.phase == .idle)
        #expect(machine.active?.text == second.text)

        _ = machine.handle(.checkRequested(second))
        #expect(machine.phase == .checking)
        #expect(
            machine.handle(.reply(revision: firstRevision, selection: first.selection, outcome: .unchanged)).isEmpty)
        #expect(machine.phase == .checking)

        _ = machine.handle(
            .reply(
                revision: machine.revision,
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

    @Test("Selection change cancels checking, suggesting and clean states")
    func selectionChangeInvalidates() {
        var checking = WatcherStateMachine()
        let snap = snapshot("Lubie kawe")
        _ = checking.handle(.fieldChanged(snap))
        _ = checking.handle(.checkRequested(snap))
        let changed = checking.handle(.selectionChanged(NSRange(location: 2, length: 0)))
        #expect(changed.contains(.cancelPending))
        #expect(checking.phase == .idle)
        let staleRevision = checking.revision - 1
        let stale = checking.handle(
            .reply(
                revision: staleRevision,
                selection: snap.selection,
                outcome: .suggestion(SuggestionPayload(suggestion: "Lubię kawę", explanation: "x", category: .spelling))
            )
        )
        #expect(stale.isEmpty)
        #expect(checking.phase == .idle)

        var suggesting = WatcherStateMachine()
        _ = makeSuggestion(&suggesting, text: "Lubie kawe", suggested: "Lubię kawę", category: .spelling)
        #expect(suggesting.phase.suggestion != nil)
        let dismissed = suggesting.handle(.selectionChanged(NSRange(location: 1, length: 0)))
        #expect(dismissed.contains(.cancelPending))
        #expect(suggesting.phase == .idle)

        var clean = WatcherStateMachine()
        let cleanSnap = snapshot("To jest poprawne zdanie.")
        _ = clean.handle(.checkRequested(cleanSnap))
        _ = clean.handle(.reply(revision: clean.revision, selection: cleanSnap.selection, outcome: .unchanged))
        #expect(clean.phase == .clean)
        let cleanCancelled = clean.handle(.selectionChanged(NSRange(location: 1, length: 0)))
        #expect(cleanCancelled.contains(.cancelPending))
        #expect(clean.phase == .idle)
    }

    @Test("Field edits cancel checking, suggesting and clean states")
    func fieldEditInvalidates() {
        var checking = WatcherStateMachine()
        let snap = snapshot("Lubie kawe")
        _ = checking.handle(.checkRequested(snap))
        #expect(checking.phase == .checking)
        let checkingEdit = checking.handle(.fieldChanged(snapshot("Lubie kawe i herbate")))
        #expect(checkingEdit.contains(.cancelPending))
        #expect(checking.phase == .idle)

        var suggesting = WatcherStateMachine()
        _ = makeSuggestion(&suggesting, text: "Lubie kawe", suggested: "Lubię kawę", category: .spelling)
        let suggestingEdit = suggesting.handle(.fieldChanged(snapshot("Lubie kawe i herbate")))
        #expect(suggestingEdit.contains(.cancelPending))
        #expect(suggesting.phase == .idle)

        var clean = WatcherStateMachine()
        let cleanSnap = snapshot("To jest poprawne zdanie.")
        _ = clean.handle(.checkRequested(cleanSnap))
        _ = clean.handle(.reply(revision: clean.revision, selection: cleanSnap.selection, outcome: .unchanged))
        #expect(clean.phase == .clean)
        let cleanEdit = clean.handle(.fieldChanged(snapshot("To jest poprawne zdanie. Dalej")))
        #expect(cleanEdit.contains(.cancelPending))
        #expect(clean.phase == .idle)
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

    @Test("Applied echo is suppressed and new typing never auto-checks")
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

        let typedText = applied.newText + " Dalej"
        let typed = snapshot(
            typedText,
            selection: NSRange(location: typedText.utf16.count, length: 0)
        )
        let typedEffects = machine.handle(.fieldChanged(typed))
        #expect(machine.phase == .idle)
        #expect(typedEffects.isEmpty)
        #expect(!hasRequest(typedEffects))

        let manual = machine.handle(.checkRequested(typed))
        #expect(machine.phase != .idle || machine.lastSuppression != nil)
        if machine.phase == .checking {
            #expect(hasRequest(manual))
        }
    }

    @Test("Failure reply surfaces error and error dismissal clears pending work")
    func failureReplySurfacesError() {
        var machine = WatcherStateMachine()
        let snap = snapshot("Wczoraj poszłem do sklepu.")
        _ = machine.handle(.checkRequested(snap))
        _ = machine.handle(
            .reply(
                revision: machine.revision, selection: snap.selection, outcome: .failure(.rateLimited(retryAfter: 12)))
        )
        #expect(machine.phase == .error(.rateLimited(retryAfter: 12)))
        let dismissed = machine.handle(.errorDismissed)
        #expect(machine.phase == .idle)
        #expect(dismissed.contains(.cancelPending))
    }

    @Test("Focus loss clears active state and cancels work")
    func focusLossClears() {
        var machine = WatcherStateMachine()
        let snap = snapshot("Lubie kawe")
        _ = machine.handle(.fieldChanged(snap))
        _ = machine.handle(.checkRequested(snap))
        #expect(machine.phase == .checking)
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
