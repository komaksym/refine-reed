import Foundation

/// Re-applies the author's line structure after a model rewrites suggestion text.
/// Language corrections come from the suggestion; blank lines, line breaks, and indentation come from the original.
public enum FormattingPreserver {
    private struct Line {
        let content: String
        let terminator: String
    }

    public static func preserve(original: String, suggestion: String) -> String {
        guard original != suggestion else { return suggestion }
        let originalLines = lines(of: original)
        let suggestionLines = lines(of: suggestion)
        let originalContent = originalLines.indices.filter {
            !originalLines[$0].content.trimmingCharacters(in: .whitespaces).isEmpty
        }
        let suggestionContent = suggestionLines.indices.filter {
            !suggestionLines[$0].content.trimmingCharacters(in: .whitespaces).isEmpty
        }
        guard !originalContent.isEmpty else { return suggestion }
        if originalContent.count == suggestionContent.count {
            return preserveLines(
                originalLines: originalLines,
                originalContent: originalContent,
                suggestionLines: suggestionLines,
                suggestionContent: suggestionContent
            )
        }
        return preserveTokens(original: original, suggestion: suggestion)
    }

    private static func preserveLines(
        originalLines: [Line],
        originalContent: [Int],
        suggestionLines: [Line],
        suggestionContent: [Int]
    ) -> String {
        var result = ""
        var contentIndex = 0
        for index in originalLines.indices {
            let line = originalLines[index]
            if contentIndex < originalContent.count && originalContent[contentIndex] == index {
                let suggestionText = suggestionLines[suggestionContent[contentIndex]].content
                    .trimmingCharacters(in: .whitespaces)
                let affixes = splitAffixes(of: line.content)
                result += affixes.leading
                result += suggestionText
                result += affixes.trailing
                contentIndex += 1
            } else {
                result += line.content
            }
            result += line.terminator
        }
        return result
    }

    /// Fallback for replies that merge or split lines: diff tokens while keeping original line-break tokens.
    private static func preserveTokens(original: String, suggestion: String) -> String {
        let old = TextDiff.tokenize(original)
        let new = TextDiff.tokenize(suggestion)
        guard !old.isEmpty, !new.isEmpty else { return suggestion }
        guard old.count <= 4_000_000 / new.count else { return suggestion }

        let oldCount = old.count
        let newCount = new.count
        var lcs = Array(repeating: Array(repeating: 0, count: newCount + 1), count: oldCount + 1)
        for i in stride(from: oldCount - 1, through: 0, by: -1) {
            for j in stride(from: newCount - 1, through: 0, by: -1) {
                if layoutEqual(old[i], new[j]) {
                    lcs[i][j] = lcs[i + 1][j + 1] + 1
                } else {
                    lcs[i][j] = max(lcs[i + 1][j], lcs[i][j + 1])
                }
            }
        }

        var result = ""
        var i = 0
        var j = 0
        while i < oldCount && j < newCount {
            if layoutEqual(old[i], new[j]) {
                result += old[i]
                i += 1
                j += 1
            } else if lcs[i + 1][j] >= lcs[i][j + 1] {
                if containsLineBreak(old[i]) { result += old[i] }
                i += 1
            } else {
                if !containsLineBreak(new[j]) { result += new[j] }
                j += 1
            }
        }
        while i < oldCount {
            if containsLineBreak(old[i]) { result += old[i] }
            i += 1
        }
        while j < newCount {
            if !containsLineBreak(new[j]) { result += new[j] }
            j += 1
        }
        return result
    }

    private static func layoutEqual(_ lhs: String, _ rhs: String) -> Bool {
        if lhs == rhs { return true }
        guard isWhitespace(lhs), isWhitespace(rhs) else { return false }
        return containsLineBreak(lhs) || containsLineBreak(rhs)
    }

    private static func isWhitespace(_ token: String) -> Bool {
        !token.isEmpty && token.allSatisfy { $0.isWhitespace }
    }

    private static func containsLineBreak(_ token: String) -> Bool {
        token.contains { $0.isNewline }
    }

    private static func splitAffixes(of content: String) -> (leading: String, trailing: String) {
        guard let first = content.firstIndex(where: { !$0.isWhitespace }) else {
            return (content, "")
        }
        let last = content.lastIndex(where: { !$0.isWhitespace }) ?? first
        let leading = String(content[..<first])
        let trailing = String(content[content.index(after: last)...])
        return (leading, trailing)
    }

    private static func lines(of text: String) -> [Line] {
        var result: [Line] = []
        var content = ""
        for character in text {
            if character.isNewline {
                result.append(Line(content: content, terminator: String(character)))
                content = ""
            } else {
                content.append(character)
            }
        }
        result.append(Line(content: content, terminator: ""))
        return result
    }
}
