import AppKit
import Foundation
import ReedCore
import SwiftUI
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

        let overflow = SuggestionCardLayout.overflowCaps(
            naturalHeight: 500,
            maxHeight: 460,
            explanationVisible: true
        )
        #expect(overflow.diffHeight == 160)
        #expect(overflow.chipsHeight == SuggestionCardLayout.maxChipsHeight)
        #expect(overflow.explanationHeight == SuggestionCardLayout.maxExplanationHeight)
        #expect(overflow.tighteningChips().chipsHeight == SuggestionCardLayout.minChipsHeight)

        let severe = SuggestionCardLayout.overflowCaps(
            naturalHeight: 900,
            maxHeight: 460,
            explanationVisible: false
        )
        #expect(severe.diffHeight == SuggestionCardLayout.minDiffHeight)
        #expect(severe.explanationHeight == nil)
    }

    @Test("Overflow reduction bounds a three-paragraph suggestion with Why open")
    @MainActor
    func overflowReductionBoundsThreeParagraphSuggestionWithWhyOpen() {
        let original =
            "Yesterday i went to the market and buyed fresh bread for the dinner. "
            + "The baker was very kind and gave us an extra loaf for free. "
            + "We walked back home along the river and enjoyed the morning sun.\n\n"
            + "My freind asked me too bring a bottle of water, but i forgot it at home. "
            + "She laughed and handed me her spare bottle before we left. "
            + "The walk to the office took only ten minutes today.\n\n"
            + "We sat outside becuase the weather was beautyfull, and we definately enjoyed planning our next trip. "
            + "Everyone agreed that the weekend had been calm and productive. "
            + "We decided to meet again next Friday after work."
        let suggested =
            "Yesterday I went to the market and bought fresh bread for dinner. "
            + "The baker was very kind and gave us an extra loaf for free. "
            + "We walked back home along the river and enjoyed the morning sun.\n\n"
            + "My friend asked me to bring a bottle of water, but I forgot it at home. "
            + "She laughed and handed me her spare bottle before we left. "
            + "The walk to the office took only ten minutes today.\n\n"
            + "We sat outside because the weather was beautiful, and we definitely enjoyed planning our next trip. "
            + "Everyone agreed that the weekend had been calm and productive. "
            + "We decided to meet again next Friday after work."
        let edits = TextDiff.edits(original: original, suggestion: suggested)
        #expect(edits.count == 9)
        let explanation =
            "The first paragraph fixes the capitalization of the pronoun and the past tense of the irregular verb, so the sentence reads naturally in standard English.\n\n"
            + "The second paragraph corrects the spelling of the noun and replaces the wrong preposition with the infinitive marker that the verb requires.\n\n"
            + "The third paragraph repairs two misspelled adjectives and one misspelled conjunction, keeping the author's voice and the three-paragraph structure intact."
        let suggestion = Suggestion(
            original: original,
            suggested: suggested,
            explanation: explanation,
            category: .spelling,
            edits: edits,
            selection: NSRange(location: (original as NSString).length, length: 0),
            revision: 1,
            language: .english
        )
        let presentation = SuggestionCardBuilder.build(
            suggestion: suggestion,
            enabledEditIDs: Set(edits.map(\.id)),
            showWhy: true
        )
        #expect(presentation.explanationVisible)
        #expect(presentation.hasMultipleEdits)

        let width = SuggestionCardLayout.preferredWidth
        let maxHeight = SuggestionCardLayout.maxCardHeight
        let builder: (CGFloat, SuggestionCardLayout.Caps) -> AnyView = { width, caps in
            AnyView(
                SuggestionCardView(
                    presentation: presentation,
                    cardWidth: width,
                    maxDiffHeight: caps.diffHeight,
                    maxChipsHeight: caps.chipsHeight,
                    maxExplanationHeight: caps.explanationHeight,
                    onApply: {},
                    onDismiss: {},
                    onToggleWhy: {},
                    onToggleEdit: { _ in }
                )
            )
        }
        let hosting = NSHostingView(rootView: AnyView(EmptyView()))
        let initial = SuggestionCardMeasurer.measure(
            width: width,
            hosting: hosting,
            caps: .defaults,
            builder: builder
        )
        #expect(ceil(initial) > maxHeight)

        let bounded = SuggestionCardMeasurer.bounded(
            width: width,
            maxHeight: maxHeight,
            explanationVisible: true,
            hosting: hosting,
            builder: builder
        )
        let diffCap = bounded.caps.diffHeight ?? SuggestionCardLayout.maxDiffHeight
        #expect(diffCap < SuggestionCardLayout.maxDiffHeight)
        #expect(diffCap >= SuggestionCardLayout.minDiffHeight)
        #expect(bounded.caps.explanationHeight == SuggestionCardLayout.maxExplanationHeight)
        #expect(ceil(bounded.height) <= maxHeight)
        let fitted = SuggestionCardLayout.fittedSize(
            preferredWidth: width,
            naturalHeight: bounded.height,
            visible: CGRect(x: 0, y: 0, width: 1440, height: 900)
        )
        #expect(ceil(bounded.height) <= fitted.height)
        #expect(fitted.height <= SuggestionCardLayout.maxCardHeight)
    }
}
