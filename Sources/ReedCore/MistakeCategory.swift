import Foundation

public enum MistakeCategory: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case punctuation
    case spelling
    case inflection
    case syntax
    case style
    case loanword

    public var title: String {
        switch self {
        case .punctuation: return "Interpunkcja"
        case .spelling: return "Ortografia"
        case .inflection: return "Fleksja"
        case .syntax: return "Składnia"
        case .style: return "Styl"
        case .loanword: return "Zapożyczenia"
        }
    }

    public var shortTitle: String {
        switch self {
        case .punctuation: return "Interpunkcja"
        case .spelling: return "Ortografia"
        case .inflection: return "Fleksja"
        case .syntax: return "Składnia"
        case .style: return "Styl"
        case .loanword: return "Zapożyczenia"
        }
    }

    public var symbolName: String {
        switch self {
        case .punctuation: return "textformat.abc.dottedunderline"
        case .spelling: return "character.book.closed"
        case .inflection: return "arrow.triangle.2.circlepath"
        case .syntax: return "text.word.spacing"
        case .style: return "wand.and.stars"
        case .loanword: return "character.bubble"
        }
    }

    public var tip: String {
        switch self {
        case .punctuation:
            return
                "Sprawdzaj przecinki przed „że”, „który” i w zdaniach podrzędnych; "
                + "nie stawiaj spacji przed znakami interpunkcyjnymi."
        case .spelling:
            return "Uważaj na polskie znaki diakrytyczne oraz pary ó/u, rz/ż i ch/h."
        case .inflection:
            return "Dopasuj przypadek, rodzaj i liczbę końcówek; przeczytaj ponownie pary rzeczownik–przymiotnik."
        case .syntax:
            return "Układaj wyrazy w naturalnej kolejności po polsku i unikaj kalk z angielskiego."
        case .style:
            return "Wybieraj krótkie, neutralne zdania i usuwaj zbędne wypełniacze."
        case .loanword:
            return "Zastępuj angielskie i ukraińskie wtrącenia polskimi słowami, gdy znaczenie pozostaje jasne."
        }
    }

    public static func parse(_ raw: String?) -> MistakeCategory? {
        guard let raw else { return nil }
        let normalized =
            raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "-", with: "_")
            .replacingOccurrences(of: " ", with: "_")
        switch normalized {
        case "punctuation", "interpunction", "punctuacja": return .punctuation
        case "spelling", "orthography", "ortografia": return .spelling
        case "inflection", "grammar", "fleksja", "flection": return .inflection
        case "syntax", "składnia", "skladnia": return .syntax
        case "style", "styl": return .style
        case "loanword", "loanwords", "english_ukrainian_loanword", "english/ukrainian_loanword",
            "english_/_ukrainian_loanword", "english_ukrainian", "anglicism", "ukrainianism",
            "zapożyczenie", "zapożyczenia":
            return .loanword
        default: return nil
        }
    }

    /// Uses the model category when valid, otherwise derives a stable local fallback.
    public static func classify(
        original: String,
        suggestion: String,
        modelCategory: MistakeCategory?,
        edits: [SelectiveEdit]
    ) -> MistakeCategory {
        if let modelCategory { return modelCategory }
        guard !edits.isEmpty else { return .style }

        let removed = edits.map(\.originalText).joined(separator: " ")
        let inserted = edits.map(\.replacement).joined(separator: " ")

        let removedTokens = LanguageGateTokenView.tokens(in: removed)
        let insertedTokens = LanguageGateTokenView.tokens(in: inserted)

        if removedTokens.contains(where: LanguageGate.isLoanwordLike) { return .loanword }
        if insertedTokens.contains(where: LanguageGate.isLoanwordLike) { return .loanword }

        let removedLetters = removed.filter { $0.isLetter || $0.isNumber }
        let insertedLetters = inserted.filter { $0.isLetter || $0.isNumber }
        if !removedLetters.isEmpty || !insertedLetters.isEmpty {
            let removedNonEmpty = removed.contains { !$0.isWhitespace }
            if !removedNonEmpty || removedLetters.isEmpty && insertedLetters.isEmpty {
                return .punctuation
            }
            if removed.contains(where: { $0.isLetter || $0.isNumber }) == false {
                return .punctuation
            }
        }
        if removed.allSatisfy({ !$0.isLetter && !$0.isNumber })
            && inserted.allSatisfy({ !$0.isLetter && !$0.isNumber })
        {
            return .punctuation
        }

        let removedWords = removedTokens
        let insertedWords = insertedTokens
        if !removedWords.isEmpty && !insertedWords.isEmpty {
            let removedMultiset = removedWords.sorted()
            let insertedMultiset = insertedWords.sorted()
            if removedMultiset == insertedMultiset && removed != inserted {
                return .syntax
            }
        }

        let stripDiacritics: (String) -> String = { value in
            value.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "pl_PL"))
        }
        let diacriticsOnly = edits.allSatisfy { edit in
            let before = edit.originalText.trimmingCharacters(in: .whitespacesAndNewlines)
            let after = edit.replacement.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !before.isEmpty, !after.isEmpty else { return false }
            if before.rangeOfCharacter(from: .whitespacesAndNewlines) != nil
                || after.rangeOfCharacter(from: .whitespacesAndNewlines) != nil
            {
                return false
            }
            return stripDiacritics(before) == stripDiacritics(after) && before != after
        }
        if diacriticsOnly { return .spelling }

        let stemChanges = edits.allSatisfy { edit in
            let before = edit.originalText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let after = edit.replacement.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard before.count >= 4, after.count >= 4 else { return false }
            let prefix = before.commonPrefix(with: after).count
            return prefix >= 3 && before != after
        }
        if stemChanges { return .inflection }

        if edits.count >= 3 { return .syntax }
        return .style
    }
}

enum LanguageGateTokenView {
    static func tokens(in text: String) -> [String] {
        let lowered = text.lowercased(with: Locale(identifier: "pl_PL"))
        var tokens: [String] = []
        var current = ""
        for character in lowered {
            if character.isLetter || character == "'" || character == "’" {
                current.append(character)
            } else if !current.isEmpty {
                tokens.append(current)
                current = ""
            }
        }
        if !current.isEmpty { tokens.append(current) }
        return tokens
    }
}
