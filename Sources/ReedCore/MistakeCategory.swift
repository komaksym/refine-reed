import Foundation

public enum MistakeCategory: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case punctuation
    case spelling
    case inflection
    case syntax
    case style
    case loanword

    public var title: String {
        title(for: .polish)
    }

    public func title(for language: ProofreadingLanguage) -> String {
        switch self {
        case .punctuation: return "Punctuation"
        case .spelling: return "Spelling"
        case .inflection: return language == .english ? "Grammar" : "Inflection"
        case .syntax: return "Syntax"
        case .style: return "Style"
        case .loanword: return "Loanword"
        }
    }

    public func displayTitle(for filter: LanguageFilter) -> String {
        if let language = filter.language { return title(for: language) }
        return self == .inflection ? "Grammar / Inflection" : title(for: .polish)
    }

    public var shortTitle: String {
        shortTitle(for: .polish)
    }

    public func shortTitle(for language: ProofreadingLanguage) -> String {
        switch self {
        case .punctuation: return "Punctuation"
        case .spelling: return "Spelling"
        case .inflection: return language == .english ? "Grammar" : "Inflection"
        case .syntax: return "Syntax"
        case .style: return "Style"
        case .loanword: return "English / Ukrainian"
        }
    }

    public var symbolName: String {
        switch self {
        case .punctuation: return "quote.opening"
        case .spelling: return "character.book.closed"
        case .inflection: return "arrow.triangle.2.circlepath"
        case .syntax: return "text.word.spacing"
        case .style: return "wand.and.stars"
        case .loanword: return "character.bubble"
        }
    }

    public var tip: String {
        tip(for: .polish)
    }

    public func tip(for language: ProofreadingLanguage) -> String {
        switch language {
        case .polish:
            switch self {
            case .punctuation:
                return "Check commas before \"że\", \"który\" and inside subordinate clauses."
            case .spelling:
                return "Watch Polish diacritics and pairs like ó/u, rz/ż, and ch/h."
            case .inflection:
                return "Match case, gender, and number endings; reread noun–adjective pairs."
            case .syntax:
                return "Keep word order natural and avoid calques from English word order."
            case .style:
                return "Prefer short, neutral sentences and cut filler words."
            case .loanword:
                return "Legacy category from earlier Polish-only versions."
            }
        case .english:
            switch self {
            case .punctuation:
                return "Check commas in compound sentences, introductory clauses, and lists."
            case .spelling:
                return "Keep spelling consistent within your US or UK variety."
            case .inflection:
                return "Check articles (a, an, the), verb tense, agreement, and prepositions."
            case .syntax:
                return "Keep English word order clear and watch for literal calques from Polish."
            case .style:
                return "Prefer direct, concise sentences without unnecessary rewrites."
            case .loanword:
                return "Legacy category from earlier Polish-only versions."
            }
        }
    }

    public func displayTip(for filter: LanguageFilter) -> String {
        if let language = filter.language { return tip(for: language) }
        switch self {
        case .punctuation:
            return "Check commas around subordinate and introductory clauses before sending."
        case .spelling:
            return "Watch Polish diacritics and keep English US or UK spelling consistent."
        case .inflection:
            return "Match Polish endings and check English articles, verb forms, and prepositions."
        case .syntax:
            return "Keep word order natural and avoid literal calques between Polish and English."
        case .style:
            return "Prefer short, clear sentences without unnecessary rewrites."
        case .loanword:
            return "Legacy category from earlier Polish-only versions."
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

    /// Uses the model category when valid, otherwise derives a stable local fallback without loanword detection.
    public static func classify(
        original: String,
        suggestion: String,
        modelCategory: MistakeCategory?,
        edits: [SelectiveEdit],
        language: ProofreadingLanguage = .polish
    ) -> MistakeCategory {
        if let modelCategory { return modelCategory }
        guard !edits.isEmpty else { return .style }

        let removed = edits.map(\.originalText).joined(separator: " ")
        let inserted = edits.map(\.replacement).joined(separator: " ")

        let removedTokens = LanguageGateTokenView.tokens(in: removed, language: language)
        let insertedTokens = LanguageGateTokenView.tokens(in: inserted, language: language)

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

        if !removedTokens.isEmpty && !insertedTokens.isEmpty {
            let removedMultiset = removedTokens.sorted()
            let insertedMultiset = insertedTokens.sorted()
            if removedMultiset == insertedMultiset && removed != inserted {
                return .syntax
            }
        }

        if language == .polish {
            let stripDiacritics: (String) -> String = { value in
                value.folding(
                    options: [.diacriticInsensitive, .caseInsensitive],
                    locale: Locale(identifier: "pl_PL")
                )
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
        }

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
    static func tokens(in text: String, language: ProofreadingLanguage = .polish) -> [String] {
        let locale = Locale(identifier: language == .english ? "en_US" : "pl_PL")
        let lowered = text.lowercased(with: locale)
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
