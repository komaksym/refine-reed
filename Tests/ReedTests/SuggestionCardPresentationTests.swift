import AppKit
import Foundation
import ReedCore
import Testing

@testable import ReedKit

@Suite("Suggestion card presentation and key routing")
@MainActor
struct SuggestionCardPresentationTests {
    private func makeSuggestion(
        original: String = "Lubie kawe",
        suggested: String = "Lubię kawę",
        category: MistakeCategory = .spelling,
        explanation: String = "First sentence. Second sentence.\n- Third line"
    ) -> Suggestion {
        Suggestion(
            original: original,
            suggested: suggested,
            explanation: explanation,
            category: category,
            edits: TextDiff.edits(original: original, suggestion: suggested),
            selection: NSRange(location: original.utf16.count, length: 0),
            revision: 1
        )
    }

    @Test("Presentation exposes header, selective preview and explanation state")
    func presentation() {
        let suggestion = makeSuggestion()
        let full = SuggestionCardBuilder.build(
            suggestion: suggestion,
            enabledEditIDs: [0, 1],
            showWhy: false
        )
        #expect(full.headerTitle == "Spelling")
        #expect(full.whyButtonTitle == "Why")
        #expect(full.explanationHeading == "Explanation")
        #expect(full.applyTitle == "Apply")
        #expect(full.applyHint == "Tab")
        #expect(full.dismissTitle == "Dismiss")
        #expect(full.dismissHint == "Esc")
        #expect(full.hasMultipleEdits)
        #expect(full.canApply)
        #expect(full.previewText == "Lubię kawę")
        #expect(full.explanation == "First sentence. Second sentence.\n- Third line")
        #expect(!full.explanationVisible)

        let partial = SuggestionCardBuilder.build(
            suggestion: suggestion,
            enabledEditIDs: [0],
            showWhy: true
        )
        #expect(partial.previewText == "Lubię kawe")
        #expect(partial.enabledEditIDs == [0])
        #expect(partial.explanationVisible)
        #expect(partial.segments.contains(.removed("Lubie")))
        #expect(partial.segments.contains(.inserted("Lubię")))
        #expect(!partial.segments.contains(.removed("kawe")))

        let none = SuggestionCardBuilder.build(
            suggestion: suggestion,
            enabledEditIDs: [],
            showWhy: false
        )
        #expect(!none.canApply)
        #expect(none.previewText == "Lubie kawe")
        #expect(
            !none.segments.contains { segment in
                if case .inserted = segment { return true }
                return false
            })
    }

    @Test("Attributed diff marks removed and inserted spans with wavy underlines")
    func attributedDiff() throws {
        let suggestion = makeSuggestion()
        let presentation = SuggestionCardBuilder.build(
            suggestion: suggestion,
            enabledEditIDs: [0, 1],
            showWhy: false
        )
        let attributed = presentation.attributedDiff
        let ns = attributed.string as NSString

        let removedRange = ns.range(of: "Lubie")
        #expect(removedRange.location != NSNotFound)
        let removedAttributes = attributed.attributes(at: removedRange.location, effectiveRange: nil)
        #expect(removedAttributes[.reedWavyUnderline] as? NSColor != nil)
        #expect(removedAttributes[.strikethroughStyle] as? Int == NSUnderlineStyle.single.rawValue)
        #expect(removedAttributes[.backgroundColor] as? NSColor != nil)

        let insertedRange = ns.range(of: "Lubię")
        #expect(insertedRange.location != NSNotFound)
        let insertedAttributes = attributed.attributes(at: insertedRange.location, effectiveRange: nil)
        #expect(insertedAttributes[.reedWavyUnderline] as? NSColor != nil)
        #expect(insertedAttributes[.strikethroughStyle] == nil)
        #expect(insertedAttributes[.backgroundColor] as? NSColor != nil)

        let spaceRange = ns.range(of: " ")
        #expect(spaceRange.location != NSNotFound)
        let spaceAttributes = attributed.attributes(at: spaceRange.location, effectiveRange: nil)
        #expect(spaceAttributes[.reedWavyUnderline] == nil)
        #expect(spaceAttributes[.backgroundColor] == nil)
    }

    @Test("Deleted and inserted words are separated visually in the card diff")
    func separatedDiffWords() throws {
        let suggestion = makeSuggestion()
        let presentation = SuggestionCardBuilder.build(
            suggestion: suggestion,
            enabledEditIDs: [0, 1],
            showWhy: false
        )
        let attributed = presentation.attributedDiff
        let ns = attributed.string as NSString
        let removedRange = ns.range(of: "Lubie")
        #expect(removedRange.location != NSNotFound)
        let separatorIndex = removedRange.location + removedRange.length
        #expect(ns.substring(with: NSRange(location: separatorIndex, length: 1)) == "\u{2009}")
        #expect(ns.substring(with: NSRange(location: separatorIndex + 1, length: 5)) == "Lubię")
        let separatorAttributes = attributed.attributes(at: separatorIndex, effectiveRange: nil)
        #expect(separatorAttributes[.backgroundColor] == nil)
        #expect(separatorAttributes[.reedWavyUnderline] == nil)
        #expect(separatorAttributes[.strikethroughStyle] == nil)
        let kern = (separatorAttributes[.kern] as? NSNumber)?.doubleValue ?? 0
        #expect(kern > 0)
        #expect(attributed.string.contains("kawe"))
        #expect(attributed.string.contains("kawę"))
    }

    @Test("Editor attribution keeps original text and marks only affected words")
    func editorAttribution() throws {
        let original = "Zrób review tego PR przed merge."
        let suggested = "Zrób przegląd tego PR przed scaleniem."
        let suggestion = makeSuggestion(
            original: original,
            suggested: suggested,
            category: .loanword
        )
        let editor = SuggestionCardBuilder.attributedEditorText(original: original, edits: suggestion.edits)
        #expect(editor.string == original)
        let ns = editor.string as NSString

        let review = ns.range(of: "review")
        #expect(review.location != NSNotFound)
        let reviewAttributes = editor.attributes(at: review.location, effectiveRange: nil)
        #expect(reviewAttributes[.reedWavyUnderline] as? NSColor != nil)
        #expect(reviewAttributes[.foregroundColor] as? NSColor != nil)

        let merge = ns.range(of: "merge")
        #expect(merge.location != NSNotFound)
        #expect(editor.attributes(at: merge.location, effectiveRange: nil)[.reedWavyUnderline] as? NSColor != nil)

        let unaffected = ns.range(of: "Zrób")
        #expect(unaffected.location != NSNotFound)
        #expect(editor.attributes(at: unaffected.location, effectiveRange: nil)[.reedWavyUnderline] == nil)
        #expect(editor.attributes(at: unaffected.location, effectiveRange: nil)[.foregroundColor] as? NSColor != nil)
    }

    @Test("Status cards share a compact width while suggestion cards keep full width")
    func compactStatusWidth() {
        #expect(SuggestionCardLayout.preferredWidth == 420)
        #expect(SuggestionCardLayout.compactWidth >= 220)
        #expect(SuggestionCardLayout.compactWidth <= 260)
        let compact = SuggestionCardLayout.fittedSize(
            preferredWidth: SuggestionCardLayout.compactWidth,
            naturalHeight: 44,
            visible: CGRect(x: 0, y: 0, width: 1440, height: 900)
        )
        #expect(compact.width == SuggestionCardLayout.compactWidth)
        let full = SuggestionCardLayout.fittedSize(
            preferredWidth: SuggestionCardLayout.preferredWidth,
            naturalHeight: 44,
            visible: CGRect(x: 0, y: 0, width: 1440, height: 900)
        )
        #expect(full.width == SuggestionCardLayout.preferredWidth)
    }

    @Test("Long diffs wrap to a finite height and fit inside the screen cap")
    func longDiffFits() throws {
        let original =
            "Wczoraj koło południa poszłem z moim starszym bratem do nowo otwartego sklepu na rogu ulicy i kupilem świeży chleb, masło oraz kawe."
        let suggested =
            "Wczoraj koło południa poszedłem z moim starszym bratem do nowo otwartego sklepu na rogu ulicy i kupiłem świeży chleb, masło oraz kawę."
        let suggestion = makeSuggestion(original: original, suggested: suggested)
        let presentation = SuggestionCardBuilder.build(
            suggestion: suggestion,
            enabledEditIDs: Set(suggestion.edits.map(\.id)),
            showWhy: false
        )
        let container = WavyContainerView(frame: NSRect(x: 0, y: 0, width: 390, height: 20))
        container.setAttributedText(presentation.attributedDiff)
        let narrow = container.fittingHeight(for: 390)
        let wide = container.fittingHeight(for: 700)
        #expect(narrow.isFinite)
        #expect(narrow > 40)
        #expect(narrow >= wide)
        let fitted = SuggestionCardLayout.fittedSize(
            preferredWidth: 420,
            naturalHeight: narrow + 220,
            visible: CGRect(x: 0, y: 0, width: 1000, height: 500)
        )
        #expect(fitted.height <= 484)
    }

    @Test("Explanation bullets split sentences and strip dash prefixes")
    func explanationBullets() {
        let bullets = SuggestionCardBuilder.bullets(
            from: "First sentence. Second sentence.\n- Third line\n– Fourth line"
        )
        #expect(bullets == ["First sentence.", "Second sentence.", "Third line", "Fourth line"])
        #expect(SuggestionCardBuilder.bullets(from: "   ") == [])
        #expect(SuggestionCardBuilder.bullets(from: "One plain reason.") == ["One plain reason."])
    }

    @Test("Tab applies and Esc dismisses only while card is visible")
    func keyRouting() {
        let suggestion = makeSuggestion()
        let suggesting = WatcherPhase.suggesting(suggestion)
        #expect(SuggestionKeyRouter.action(keyCode: 48, modifiers: [], phase: suggesting) == .apply)
        #expect(SuggestionKeyRouter.action(keyCode: 48, modifiers: [.shift], phase: suggesting) == .ignore)
        #expect(SuggestionKeyRouter.action(keyCode: 48, modifiers: [.command], phase: suggesting) == .ignore)
        #expect(SuggestionKeyRouter.action(keyCode: 53, modifiers: [], phase: suggesting) == .dismiss)
        #expect(SuggestionKeyRouter.action(keyCode: 53, modifiers: [.option], phase: suggesting) == .ignore)
        #expect(SuggestionKeyRouter.action(keyCode: 36, modifiers: [], phase: suggesting) == .ignore)
        #expect(SuggestionKeyRouter.action(keyCode: 48, modifiers: [], phase: .idle) == .ignore)
        #expect(SuggestionKeyRouter.action(keyCode: 53, modifiers: [], phase: .idle) == .ignore)
        #expect(SuggestionKeyRouter.action(keyCode: 48, modifiers: [], phase: .checking) == .ignore)
        #expect(SuggestionKeyRouter.action(keyCode: 53, modifiers: [], phase: .checking) == .dismiss)
        #expect(SuggestionKeyRouter.action(keyCode: 48, modifiers: [], phase: .notice(.tooShort)) == .ignore)
        #expect(SuggestionKeyRouter.action(keyCode: 53, modifiers: [], phase: .notice(.tooShort)) == .dismiss)
        #expect(SuggestionKeyRouter.action(keyCode: 48, modifiers: [], phase: .clean) == .ignore)
        #expect(SuggestionKeyRouter.action(keyCode: 53, modifiers: [], phase: .clean) == .dismiss)
        #expect(SuggestionKeyRouter.action(keyCode: 48, modifiers: [], phase: .error(.missingAPIKey)) == .ignore)
        #expect(SuggestionKeyRouter.action(keyCode: 53, modifiers: [], phase: .error(.missingAPIKey)) == .dismiss)
        for phase in [WatcherPhase.idle, .notice(.tooShort), .checking, suggesting, .clean, .error(.missingAPIKey)] {
            #expect(
                SuggestionKeyRouter.action(
                    keyCode: SuggestionKeyRouter.triggerKeyCode,
                    modifiers: SuggestionKeyRouter.triggerModifiers,
                    phase: phase
                ) == .triggerCheck
            )
        }
    }

    @Test("Preview of single-edit suggestions hides the edit toggle row")
    func singleEditPresentation() {
        let suggestion = makeSuggestion(
            original: "Wczoraj poszłem do sklepu.",
            suggested: "Wczoraj poszedłem do sklepu.",
            category: .inflection
        )
        let presentation = SuggestionCardBuilder.build(
            suggestion: suggestion,
            enabledEditIDs: [0],
            showWhy: false
        )
        #expect(!presentation.hasMultipleEdits)
        #expect(presentation.headerTitle == "Inflection")
        #expect(presentation.previewText == "Wczoraj poszedłem do sklepu.")

        let loanword = makeSuggestion(
            original: "Zrób review tego PR.",
            suggested: "Zrób przegląd tego PR.",
            category: .loanword
        )
        let loanwordPresentation = SuggestionCardBuilder.build(
            suggestion: loanword,
            enabledEditIDs: [0],
            showWhy: false
        )
        #expect(loanwordPresentation.headerTitle == "English / Ukrainian")

        let englishGrammar = Suggestion(
            original: "She depend from me.",
            suggested: "She depends on me.",
            explanation: "Fixed agreement and preposition.",
            category: .inflection,
            edits: TextDiff.edits(original: "She depend from me.", suggestion: "She depends on me."),
            selection: NSRange(location: 19, length: 0),
            revision: 1,
            language: .english
        )
        let englishPresentation = SuggestionCardBuilder.build(
            suggestion: englishGrammar,
            enabledEditIDs: Set(englishGrammar.edits.map(\.id)),
            showWhy: false
        )
        #expect(englishPresentation.headerTitle == "Grammar")
    }
}
