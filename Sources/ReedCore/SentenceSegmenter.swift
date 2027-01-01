import Foundation

/// A UTF-16 sentence slice taken from a larger editable field.
public struct SentenceExcerpt: Equatable, Sendable {
    public let text: String
    public let range: NSRange

    public init(text: String, range: NSRange) {
        self.text = text
        self.range = range
    }
}

/// Finds the text around an edit so requests and replacements stay local.
public enum SentenceSegmenter {
    private static let terminators: Set<UInt16> = [46, 33, 63, 0x2026]  // . ! ? …
    private static let closingCharacters: Set<UInt16> = [34, 39, 41, 0x201D, 0x2019, 0x00BB]  // " ' ) ” ’ »

    public static func excerpt(
        in text: String,
        around selection: NSRange,
        changedRange: NSRange? = nil,
        explicitRange: NSRange? = nil,
        previousText: String? = nil
    ) -> SentenceExcerpt {
        let ns = text as NSString
        if let explicitRange, isValid(explicitRange, inLength: ns.length) {
            return SentenceExcerpt(text: ns.substring(with: explicitRange), range: explicitRange)
        }
        if changedRange == nil, previousText == nil,
            let scoped = scopedRange(in: ns, around: selection)
        {
            return SentenceExcerpt(text: ns.substring(with: scoped), range: scoped)
        }
        var range = sentenceRange(in: text, around: selection, changedRange: changedRange)
        if let previousText,
            let continuation = continuationRange(
                in: text,
                previousText: previousText,
                currentRange: range,
                changedRange: changedRange
            )
        {
            range = continuation
        }
        return SentenceExcerpt(text: ns.substring(with: range), range: range)
    }

    public static func sentenceRange(
        in text: String,
        around selection: NSRange,
        changedRange: NSRange? = nil
    ) -> NSRange {
        let ns = text as NSString
        let length = ns.length
        guard length > 0 else { return NSRange(location: 0, length: 0) }

        var focusStart = clampedSelection(selection, inLength: length).location
        var focusEnd = clampedSelection(selection, inLength: length).upperBound

        if let changedRange, isValid(changedRange, inLength: length) {
            focusStart = changedRange.location
            focusEnd = changedRange.upperBound
        }

        let anchor: Int
        if focusEnd > focusStart {
            var found: Int?
            var index = focusStart
            while index < focusEnd {
                if !isWhitespace(ns, at: index) {
                    found = index
                    break
                }
                index += 1
            }
            anchor =
                found ?? previousNonWhitespace(ns, before: focusStart)
                ?? nextNonWhitespace(ns, from: focusEnd) ?? min(focusStart, length - 1)
        } else {
            let location = min(max(0, focusStart), length)
            if location < length && !isWhitespace(ns, at: location) {
                anchor = location
            } else if location > 0 {
                anchor =
                    previousNonWhitespace(ns, before: location)
                    ?? nextNonWhitespace(ns, from: location) ?? min(location, length - 1)
            } else {
                anchor = nextNonWhitespace(ns, from: 0) ?? 0
            }
        }

        let anchorIndex = min(max(0, anchor), length - 1)

        var start = 0
        var index = anchorIndex - 1
        while index >= 0 {
            if terminators.contains(ns.character(at: index)) {
                start = index + 1
                break
            }
            index -= 1
        }
        while start < anchorIndex && isWhitespace(ns, at: start) {
            start += 1
        }

        var end = length
        var cursor = anchorIndex
        while cursor < length {
            if terminators.contains(ns.character(at: cursor)) {
                end = cursor + 1
                while end < length && closingCharacters.contains(ns.character(at: end)) {
                    end += 1
                }
                break
            }
            cursor += 1
        }
        while end > start && isWhitespace(ns, at: end - 1) {
            end -= 1
        }
        if end < start {
            end = start
        }
        return NSRange(location: start, length: end - start)
    }

    /// UTF-16 range of the new text that differs from the old text.
    public static func changedRange(from old: String, to new: String) -> NSRange {
        let oldNS = old as NSString
        let newNS = new as NSString
        let common = commonEdges(oldNS, newNS)
        return NSRange(location: common.prefix, length: max(0, newNS.length - common.prefix - common.suffix))
    }

    /// UTF-16 range of the old text that differs from the new text.
    public static func changedRangeInOriginal(from old: String, to new: String) -> NSRange {
        let oldNS = old as NSString
        let newNS = new as NSString
        let common = commonEdges(oldNS, newNS)
        return NSRange(location: common.prefix, length: max(0, oldNS.length - common.prefix - common.suffix))
    }

    private static func commonEdges(_ oldNS: NSString, _ newNS: NSString) -> (prefix: Int, suffix: Int) {
        let oldLength = oldNS.length
        let newLength = newNS.length
        let minimum = min(oldLength, newLength)
        var prefix = 0
        while prefix < minimum && oldNS.character(at: prefix) == newNS.character(at: prefix) {
            prefix += 1
        }
        var suffix = 0
        while suffix < minimum - prefix
            && oldNS.character(at: oldLength - 1 - suffix) == newNS.character(at: newLength - 1 - suffix)
        {
            suffix += 1
        }
        return (prefix, suffix)
    }

    private static func continuationRange(
        in text: String,
        previousText: String,
        currentRange: NSRange,
        changedRange: NSRange?
    ) -> NSRange? {
        let ns = text as NSString
        let previous = previousText as NSString
        guard previous.length > 0, ns.length > previous.length else { return nil }
        guard ns.substring(to: previous.length) == previousText else { return nil }
        guard terminators.contains(previous.character(at: previous.length - 1)) else { return nil }
        if let changedRange, changedRange.location < previous.length { return nil }
        guard currentRange.location >= previous.length else { return nil }
        let appended = ns.substring(from: previous.length)
        if appended.unicodeScalars.contains(where: { scalar in
            scalar.value == 46 || scalar.value == 33 || scalar.value == 63 || scalar.value == 0x2026
        }) {
            return nil
        }
        let appendedWord = appended.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !appendedWord.isEmpty, !appendedWord.contains(where: { $0.isWhitespace }) else { return nil }
        let previousRange = sentenceRange(
            in: previousText,
            around: NSRange(location: previous.length, length: 0)
        )
        var end = ns.length
        while end > previousRange.location && isWhitespace(ns, at: end - 1) {
            end -= 1
        }
        guard end > previousRange.location else { return nil }
        return NSRange(location: previousRange.location, length: end - previousRange.location)
    }

    private static func scopedRange(in ns: NSString, around selection: NSRange) -> NSRange? {
        let length = ns.length
        guard length > 0 else { return nil }
        let clamped = clampedSelection(selection, inLength: length)
        if clamped.length > 0 {
            return clamped
        }
        return paragraphRange(in: ns, around: clamped.location)
    }

    /// Returns the non-empty block of lines around the caret, excluding surrounding blank lines.
    private static func paragraphRange(in ns: NSString, around location: Int) -> NSRange? {
        var lines: [NSRange] = []
        var cursor = 0
        while cursor < ns.length {
            var end = cursor
            while end < ns.length && !isLineBreak(ns.character(at: end)) {
                end += 1
            }
            lines.append(NSRange(location: cursor, length: end - cursor))
            if end >= ns.length { break }
            if ns.character(at: end) == 13 && end + 1 < ns.length && ns.character(at: end + 1) == 10 {
                cursor = end + 2
            } else {
                cursor = end + 1
            }
        }
        guard !lines.isEmpty else { return nil }

        var current = lines.count - 1
        let clamped = min(max(0, location), ns.length)
        for (index, line) in lines.enumerated() where clamped >= line.location && clamped <= line.location + line.length
        {
            current = index
            break
        }
        func isContent(_ index: Int) -> Bool {
            let line = ns.substring(with: lines[index])
            return !line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        if !isContent(current) {
            if let previous = stride(from: current - 1, through: 0, by: -1).first(where: { isContent($0) }) {
                current = previous
            } else if let next = lines.indices.first(where: { $0 > current && isContent($0) }) {
                current = next
            } else {
                return nil
            }
        }
        var first = current
        var last = current
        while first > 0 && isContent(first - 1) { first -= 1 }
        while last + 1 < lines.count && isContent(last + 1) { last += 1 }
        let start = lines[first].location
        let end = lines[last].location + lines[last].length
        guard end >= start else { return nil }
        return NSRange(location: start, length: end - start)
    }

    private static func isLineBreak(_ unit: UInt16) -> Bool {
        unit == 10 || unit == 13 || unit == 0x2028 || unit == 0x2029
    }

    private static func clampedSelection(_ selection: NSRange, inLength length: Int) -> NSRange {
        guard selection.location != NSNotFound, selection.location >= 0, selection.length >= 0 else {
            return NSRange(location: length, length: 0)
        }
        let location = min(selection.location, length)
        let selectionLength = min(selection.length, length - location)
        return NSRange(location: location, length: selectionLength)
    }

    private static func isValid(_ range: NSRange, inLength length: Int) -> Bool {
        guard range.location != NSNotFound, range.location >= 0, range.length >= 0 else { return false }
        return range.location <= length && range.length <= length - range.location
    }

    private static func isWhitespace(_ ns: NSString, at index: Int) -> Bool {
        guard index >= 0, index < ns.length else { return false }
        let unit = ns.character(at: index)
        if unit == 32 || unit == 9 || unit == 10 || unit == 13 || unit == 0x00A0 {
            return true
        }
        if unit < 128 { return false }
        let scalar = Unicode.Scalar(unit)
        guard let scalar else { return false }
        return CharacterSet.whitespacesAndNewlines.contains(scalar)
    }

    private static func previousNonWhitespace(_ ns: NSString, before index: Int) -> Int? {
        var cursor = min(index, ns.length) - 1
        while cursor >= 0 {
            if !isWhitespace(ns, at: cursor) { return cursor }
            cursor -= 1
        }
        return nil
    }

    private static func nextNonWhitespace(_ ns: NSString, from index: Int) -> Int? {
        var cursor = max(0, index)
        while cursor < ns.length {
            if !isWhitespace(ns, at: cursor) { return cursor }
            cursor += 1
        }
        return nil
    }
}

extension NSRange {
    fileprivate var upperBound: Int { location + length }
}
