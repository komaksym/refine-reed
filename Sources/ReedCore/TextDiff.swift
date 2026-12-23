import Foundation

/// One selective change inside the original text. Ranges are UTF-16 offsets.
public struct SelectiveEdit: Equatable, Sendable, Codable, Identifiable {
    public let id: Int
    public let location: Int
    public let length: Int
    public let originalText: String
    public let replacement: String

    public var originalRange: NSRange {
        NSRange(location: location, length: length)
    }

    public init(id: Int, originalRange: NSRange, originalText: String, replacement: String) {
        self.id = id
        self.location = originalRange.location
        self.length = originalRange.length
        self.originalText = originalText
        self.replacement = replacement
    }

    private enum CodingKeys: String, CodingKey {
        case id, location, length, originalText, replacement
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(Int.self, forKey: .id)
        location = try container.decode(Int.self, forKey: .location)
        length = try container.decode(Int.self, forKey: .length)
        originalText = try container.decode(String.self, forKey: .originalText)
        replacement = try container.decode(String.self, forKey: .replacement)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(location, forKey: .location)
        try container.encode(length, forKey: .length)
        try container.encode(originalText, forKey: .originalText)
        try container.encode(replacement, forKey: .replacement)
    }
}

public enum DiffSegment: Equatable, Sendable {
    case equal(String)
    case removed(String)
    case inserted(String)
}

public struct AppliedChange: Equatable, Sendable {
    public let text: String
    public let selection: NSRange
    public let edits: [SelectiveEdit]

    public init(text: String, selection: NSRange, edits: [SelectiveEdit]) {
        self.text = text
        self.selection = selection
        self.edits = edits
    }
}

/// Word-level diff used by both the card UI and selective edit application.
public enum TextDiff {
    private enum TokenKind {
        case word, space, other
    }

    private enum Operation {
        case equal(String)
        case delete(String)
        case insert(String)
    }

    public static func tokenize(_ text: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var currentKind: TokenKind?

        func flush() {
            if !current.isEmpty {
                tokens.append(current)
                current = ""
            }
        }

        for character in text {
            let kind: TokenKind
            if character.isWhitespace {
                kind = .space
            } else if character.isLetter || character.isNumber || character == "_" || character == "'"
                || character == "’"
            {
                kind = .word
            } else {
                kind = .other
            }

            if kind == .other {
                flush()
                tokens.append(String(character))
                currentKind = nil
            } else if kind == currentKind {
                current.append(character)
            } else {
                flush()
                current.append(character)
                currentKind = kind
            }
        }
        flush()
        return tokens
    }

    public static func edits(original: String, suggestion: String) -> [SelectiveEdit] {
        guard original != suggestion else { return [] }
        let oldTokens = tokenize(original)
        let newTokens = tokenize(suggestion)
        guard !oldTokens.isEmpty || !newTokens.isEmpty else { return [] }

        let operations: [Operation]
        if oldTokens.isEmpty {
            operations = newTokens.map { .insert($0) }
        } else if newTokens.isEmpty {
            operations = oldTokens.map { .delete($0) }
        } else if oldTokens.count * newTokens.count > 4_000_000 {
            return [
                SelectiveEdit(
                    id: 0,
                    originalRange: NSRange(location: 0, length: original.utf16.count),
                    originalText: original,
                    replacement: suggestion
                )
            ]
        } else {
            operations = diffOperations(old: oldTokens, new: newTokens)
        }

        var result: [SelectiveEdit] = []
        var originalOffset = 0
        var pendingStart: Int?
        var pendingOriginal = ""
        var pendingReplacement = ""
        var pendingLength = 0

        func flushPending() {
            guard pendingStart != nil || !pendingOriginal.isEmpty || !pendingReplacement.isEmpty else { return }
            if pendingOriginal != pendingReplacement {
                let start = pendingStart ?? originalOffset
                result.append(
                    SelectiveEdit(
                        id: result.count,
                        originalRange: NSRange(location: start, length: pendingLength),
                        originalText: pendingOriginal,
                        replacement: pendingReplacement
                    )
                )
            }
            pendingStart = nil
            pendingOriginal = ""
            pendingReplacement = ""
            pendingLength = 0
        }

        for operation in operations {
            switch operation {
            case .equal(let token):
                flushPending()
                originalOffset += token.utf16.count
            case .delete(let token):
                if pendingStart == nil { pendingStart = originalOffset }
                pendingOriginal += token
                pendingLength += token.utf16.count
                originalOffset += token.utf16.count
            case .insert(let token):
                if pendingStart == nil { pendingStart = originalOffset }
                pendingReplacement += token
            }
        }
        flushPending()
        return result
    }

    private static func diffOperations(old: [String], new: [String]) -> [Operation] {
        let oldCount = old.count
        let newCount = new.count
        var lcs = Array(repeating: Array(repeating: 0, count: newCount + 1), count: oldCount + 1)
        if oldCount > 0 && newCount > 0 {
            for i in stride(from: oldCount - 1, through: 0, by: -1) {
                for j in stride(from: newCount - 1, through: 0, by: -1) {
                    if old[i] == new[j] {
                        lcs[i][j] = lcs[i + 1][j + 1] + 1
                    } else {
                        lcs[i][j] = max(lcs[i + 1][j], lcs[i][j + 1])
                    }
                }
            }
        }

        var operations: [Operation] = []
        var i = 0
        var j = 0
        while i < oldCount && j < newCount {
            if old[i] == new[j] {
                operations.append(.equal(old[i]))
                i += 1
                j += 1
            } else if lcs[i + 1][j] >= lcs[i][j + 1] {
                operations.append(.delete(old[i]))
                i += 1
            } else {
                operations.append(.insert(new[j]))
                j += 1
            }
        }
        while i < oldCount {
            operations.append(.delete(old[i]))
            i += 1
        }
        while j < newCount {
            operations.append(.insert(new[j]))
            j += 1
        }
        return operations
    }

    public static func segments(original: String, suggestion: String) -> [DiffSegment] {
        segments(original: original, edits: edits(original: original, suggestion: suggestion))
    }

    public static func segments(original: String, edits: [SelectiveEdit]) -> [DiffSegment] {
        let sorted = edits.sorted { $0.originalRange.location < $1.originalRange.location }
        let ns = original as NSString
        var result: [DiffSegment] = []
        var cursor = 0

        func append(_ segment: DiffSegment) {
            switch (result.last, segment) {
            case (.equal(let existing)?, .equal(let text)):
                result[result.count - 1] = .equal(existing + text)
            case (.removed(let existing)?, .removed(let text)):
                result[result.count - 1] = .removed(existing + text)
            case (.inserted(let existing)?, .inserted(let text)):
                result[result.count - 1] = .inserted(existing + text)
            default:
                result.append(segment)
            }
        }

        for edit in sorted {
            let start = max(0, min(edit.originalRange.location, ns.length))
            let end = max(start, min(start + edit.originalRange.length, ns.length))
            if start > cursor {
                append(.equal(ns.substring(with: NSRange(location: cursor, length: start - cursor))))
            }
            let removed = ns.substring(with: NSRange(location: start, length: end - start))
            if !removed.isEmpty { append(.removed(removed)) }
            if !edit.replacement.isEmpty { append(.inserted(edit.replacement)) }
            cursor = end
        }
        if cursor < ns.length {
            append(.equal(ns.substring(with: NSRange(location: cursor, length: ns.length - cursor))))
        }
        return result
    }

    public static func apply(edits: [SelectiveEdit], to original: String) -> String {
        let mutable = NSMutableString(string: original)
        let sorted = edits.sorted { $0.originalRange.location > $1.originalRange.location }
        for edit in sorted {
            let range = edit.originalRange
            guard range.location >= 0, range.length >= 0, range.location + range.length <= mutable.length else {
                continue
            }
            mutable.replaceCharacters(in: range, with: edit.replacement)
        }
        return mutable as String
    }

    /// Applies any subset of edits and maps the original caret into the new text.
    public static func applyChange(
        edits: [SelectiveEdit],
        to original: String,
        selection: NSRange
    ) -> AppliedChange? {
        guard !edits.isEmpty else { return nil }
        let sorted = edits.sorted { $0.originalRange.location < $1.originalRange.location }
        let originalLength = original.utf16.count
        var lastEnd = 0
        for edit in sorted {
            let start = edit.originalRange.location
            let end = start + edit.originalRange.length
            guard start >= lastEnd, end <= originalLength else { return nil }
            lastEnd = end
        }

        let newText = apply(edits: sorted, to: original)
        let caret = max(0, min(selection.location, originalLength))
        var delta = 0
        for edit in sorted {
            if edit.originalRange.location <= caret {
                delta += edit.replacement.utf16.count - edit.originalRange.length
            }
        }
        let newCaret = max(0, min(caret + delta, newText.utf16.count))
        return AppliedChange(text: newText, selection: NSRange(location: newCaret, length: 0), edits: sorted)
    }
}
