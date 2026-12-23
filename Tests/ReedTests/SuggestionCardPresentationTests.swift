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
        #expect(full.headerTitle == "Spelling – Polish")
        #expect(full.whyButtonTitle == "Why")
        #expect(full.explanationHeading == "Explanation – Polish")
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
        #expect(SuggestionKeyRouter.action(keyCode: 48, modifiers: [], phase: .debouncing) == .ignore)
        #expect(SuggestionKeyRouter.action(keyCode: 48, modifiers: [], phase: .checking) == .ignore)
        #expect(SuggestionKeyRouter.action(keyCode: 48, modifiers: [], phase: .error(.missingAPIKey)) == .ignore)
        #expect(SuggestionKeyRouter.action(keyCode: 53, modifiers: [], phase: .error(.missingAPIKey)) == .dismiss)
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
        #expect(presentation.headerTitle == "Inflection – Polish")
        #expect(presentation.previewText == "Wczoraj poszedłem do sklepu.")
    }
}
