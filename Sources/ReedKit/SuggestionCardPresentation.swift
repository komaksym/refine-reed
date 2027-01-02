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
            headerTitle: suggestion.category.shortTitle(for: suggestion.language),
            whyButtonTitle: "Why",
            explanationHeading: "Explanation",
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
        font: NSFont = ReedTheme.NSFonts.body
    ) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 4
        paragraph.paragraphSpacing = 6
        let baseAttributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: ReedTheme.inkNS,
            .paragraphStyle: paragraph,
        ]
        for (index, segment) in segments.enumerated() {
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
                let piece = NSMutableAttributedString(string: text, attributes: attributes)
                result.append(piece)
                if index + 1 < segments.count, case .inserted = segments[index + 1] {
                    var separator = baseAttributes
                    separator[.kern] = NSNumber(value: 4)
                    result.append(NSAttributedString(string: "\u{2009}", attributes: separator))
                }
            case .inserted(let text):
                var attributes = baseAttributes
                attributes[.font] = ReedTheme.NSFonts.bodyMedium
                attributes[.foregroundColor] = ReedTheme.insertedNS
                attributes[.backgroundColor] = ReedTheme.insertedWashNS
                attributes[.reedWavyUnderline] = ReedTheme.insertedNS
                result.append(NSAttributedString(string: text, attributes: attributes))
            }
        }
        return result
    }

    /// Original editor text with red waves under the words a suggestion changes.
    public static func attributedEditorText(
        original: String,
        edits: [SelectiveEdit],
        font: NSFont = ReedTheme.NSFonts.body
    ) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let ns = original as NSString
        let baseAttributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: ReedTheme.inkNS,
        ]
        let sorted = edits.sorted { $0.originalRange.location < $1.originalRange.location }
        var cursor = 0
        for edit in sorted {
            let start = max(0, min(edit.originalRange.location, ns.length))
            let end = max(start, min(start + edit.originalRange.length, ns.length))
            if start > cursor {
                let equal = ns.substring(with: NSRange(location: cursor, length: start - cursor))
                result.append(NSAttributedString(string: equal, attributes: baseAttributes))
            }
            if end > start {
                var attributes = baseAttributes
                attributes[.foregroundColor] = ReedTheme.removedNS
                attributes[.reedWavyUnderline] = ReedTheme.removedNS
                let removed = ns.substring(with: NSRange(location: start, length: end - start))
                result.append(NSAttributedString(string: removed, attributes: attributes))
            }
            cursor = max(cursor, end)
        }
        if cursor < ns.length {
            let rest = ns.substring(with: NSRange(location: cursor, length: ns.length - cursor))
            result.append(NSAttributedString(string: rest, attributes: baseAttributes))
        }
        return result
    }
}
