import AppKit
import Foundation
import ReedCore
import Testing

@testable import ReedKit

@Suite("Suggestion card layout and formatting")
struct SuggestionCardTests {
    @Test("Apply failure error card uses the replace title")
    func applyFailureCardTitle() {
        #expect(SuggestionErrorCardView.title(for: .applyFailed) == "Could not replace text")
        #expect(SuggestionErrorCardView.title(for: .network("offline")) == "Could not check text")
        let card = SuggestionErrorCardView(
            title: SuggestionErrorCardView.title(for: .applyFailed),
            message: WatcherError.applyFailed.message,
            isMissingKey: false,
            onDismiss: {},
            onRetry: {},
            onOpenSettings: {}
        )
        #expect(card.title == "Could not replace text")
        #expect(card.message == "Could not replace the text in the active field.")
    }

    @Test("Diff preserves blank lines and paragraph spacing")
    func diffPreservesParagraphSpacing() {
        let original =
            "First line with a tpyo.\n\nSecond paragraph has anothr error.\n\n  Indented third line stays."
        let suggested =
            "First line with a typo.\n\nSecond paragraph has another error.\n\n  Indented third line stays."
        let edits = TextDiff.edits(original: original, suggestion: suggested)
        #expect(edits.count == 2)
        let attributed = SuggestionCardBuilder.attributedDiff(
            segments: TextDiff.segments(original: original, edits: edits)
        )
        #expect(attributed.string.components(separatedBy: "\n\n").count == 3)
        #expect(attributed.string.contains("\n\n  Indented third line stays."))
        let style = attributed.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        #expect(style?.lineSpacing == 4)
        #expect(style?.paragraphSpacing == 6)
        let tailStyle =
            attributed.attribute(
                .paragraphStyle,
                at: attributed.length - 1,
                effectiveRange: nil
            ) as? NSParagraphStyle
        #expect(tailStyle?.paragraphSpacing == 6)
    }

    @Test("Card layout caps height and edit chips stay within their scroll budget")
    func layoutCapsHeight() {
        #expect(SuggestionCardLayout.maxCardHeight == 460)
        #expect(SuggestionCardLayout.maxDiffHeight == 200)
        #expect(SuggestionCardLayout.maxChipsHeight == 80)
        let tall = SuggestionCardLayout.fittedSize(
            preferredWidth: 420,
            naturalHeight: 900,
            visible: CGRect(x: 0, y: 0, width: 1440, height: 900)
        )
        #expect(tall.height == SuggestionCardLayout.maxCardHeight)
        let shortVisible = SuggestionCardLayout.fittedSize(
            preferredWidth: 420,
            naturalHeight: 900,
            visible: CGRect(x: 0, y: 0, width: 1440, height: 360)
        )
        #expect(shortVisible.height <= 360 - 2 * SuggestionCardLayout.margin)
        let contentWidth = SuggestionCardLayout.preferredWidth - 2 * ReedTheme.Spacing.lg
        let twoChips = SuggestionCardLayout.chipFlowHeight(
            labels: ["i → I", "too → to"],
            availableWidth: contentWidth
        )
        #expect(twoChips <= SuggestionCardLayout.maxChipsHeight)
        let nineChips = SuggestionCardLayout.chipFlowHeight(
            labels: [
                "i → I", "buyed → bought", "the → ∅", "freind → friend", "too → to",
                "becuase → because", "beautyfull → beautiful", "definately → definitely", "a → an",
            ],
            availableWidth: contentWidth
        )
        #expect(nineChips > SuggestionCardLayout.maxChipsHeight)
    }
}
