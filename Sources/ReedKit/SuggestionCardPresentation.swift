import AppKit
import Foundation
import ReedCore

public struct SuggestionCardPresentation: Equatable {
    public let headerTitle: String
    public let whyButtonTitle: String
    public let explanationHeading: String
    public let explanation: String
    public let applyTitle: String
    public let applyHint: String
    public let dismissTitle: String
    public let dismissHint: String
    public let segments: [DiffSegment]
    public let edits: [SelectiveEdit]
    public let enabledEditIDs: Set<Int>
    public let previewText: String
    public let explanationVisible: Bool

    public var hasMultipleEdits: Bool { edits.count > 1 }
    public var canApply: Bool { !enabledEditIDs.isEmpty }
    public var attributedDiff: NSAttributedString {
        SuggestionCardBuilder.attributedDiff(segments: segments)
    }
}

public enum SuggestionCardBuilder {
    public static func build(
        suggestion: Suggestion,
        enabledEditIDs: Set<Int>,
        showWhy: Bool
    ) -> SuggestionCardPresentation {
        let enabled = suggestion.edits.filter { enabledEditIDs.contains($0.id) }
        let preview = TextDiff.apply(edits: enabled, to: suggestion.original)
        let segments = TextDiff.segments(original: suggestion.original, edits: enabled)
        return SuggestionCardPresentation(
            headerTitle: "\(suggestion.category.shortTitle) – Polish",
            whyButtonTitle: "Why",
            explanationHeading: "Explanation – Polish",
            explanation: suggestion.explanation,
            applyTitle: "Apply",
            applyHint: "Tab",
            dismissTitle: "Dismiss",
            dismissHint: "Esc",
            segments: segments,
            edits: suggestion.edits,
            enabledEditIDs: enabledEditIDs,
            previewText: preview,
            explanationVisible: showWhy
        )
    }

    public static func attributedDiff(
        segments: [DiffSegment],
        font: NSFont = .systemFont(ofSize: 14, weight: .regular)
    ) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 3
        let baseAttributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: ReedTheme.inkNS,
            .paragraphStyle: paragraph,
        ]
        for segment in segments {
            switch segment {
            case .equal(let text):
                result.append(NSAttributedString(string: text, attributes: baseAttributes))
            case .removed(let text):
                var attributes = baseAttributes
                attributes[.foregroundColor] = ReedTheme.removedNS
                attributes[.backgroundColor] = ReedTheme.removedWashNS
                attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
                attributes[.strikethroughColor] = ReedTheme.removedNS
                attributes[.reedWavyUnderline] = ReedTheme.removedNS
                result.append(NSAttributedString(string: text, attributes: attributes))
            case .inserted(let text):
                var attributes = baseAttributes
                attributes[.foregroundColor] = ReedTheme.insertedNS
                attributes[.backgroundColor] = ReedTheme.insertedWashNS
                attributes[.reedWavyUnderline] = ReedTheme.insertedNS
                result.append(NSAttributedString(string: text, attributes: attributes))
            }
        }
        return result
    }
}
