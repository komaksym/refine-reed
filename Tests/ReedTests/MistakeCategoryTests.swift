import Foundation
import Testing

@testable import ReedCore

@Suite("Mistake category")
struct MistakeCategoryTests {
    @Test("Parses aliases and rejects unknown values")
    func parseAliases() {
        #expect(MistakeCategory.parse("punctuation") == .punctuation)
        #expect(MistakeCategory.parse("Spelling") == .spelling)
        #expect(MistakeCategory.parse("inflection") == .inflection)
        #expect(MistakeCategory.parse("syntax") == .syntax)
        #expect(MistakeCategory.parse("style") == .style)
        #expect(MistakeCategory.parse("loanword") == .loanword)
        #expect(MistakeCategory.parse("English/Ukrainian loanword") == .loanword)
        #expect(MistakeCategory.parse("english_ukrainian_loanword") == .loanword)
        #expect(MistakeCategory.parse("grammar") == .inflection)
        #expect(MistakeCategory.parse("unknown-category") == nil)
        #expect(MistakeCategory.parse(nil) == nil)
    }

    @Test("Model category wins when provided")
    func modelCategoryWins() {
        let edits = TextDiff.edits(original: "Zrób review", suggestion: "Zrób przegląd")
        let category = MistakeCategory.classify(
            original: "Zrób review",
            suggestion: "Zrób przegląd",
            modelCategory: .style,
            edits: edits
        )
        #expect(category == .style)
    }

    @Test("Heuristic detects punctuation-only changes")
    func punctuationHeuristic() {
        let edits = TextDiff.edits(original: "To jest dobrze", suggestion: "To jest dobrze.")
        #expect(
            MistakeCategory.classify(
                original: "To jest dobrze", suggestion: "To jest dobrze.", modelCategory: nil, edits: edits)
                == .punctuation)
        let comma = TextDiff.edits(original: "Dobrze , jest", suggestion: "Dobrze, jest")
        #expect(
            MistakeCategory.classify(
                original: "Dobrze , jest", suggestion: "Dobrze, jest", modelCategory: nil, edits: comma) == .punctuation
        )
    }

    @Test("Heuristic detects English and Ukrainian loanwords")
    func loanwordHeuristic() {
        let english = TextDiff.edits(original: "Zrób review tego", suggestion: "Zrób przegląd tego")
        #expect(
            MistakeCategory.classify(
                original: "Zrób review tego", suggestion: "Zrób przegląd tego", modelCategory: nil, edits: english)
                == .loanword)

        let ukrainian = TextDiff.edits(original: "Dzień dobry дякую", suggestion: "Dzień dobry, dziękuję")
        #expect(
            MistakeCategory.classify(
                original: "Dzień dobry дякую", suggestion: "Dzień dobry, dziękuję", modelCategory: nil, edits: ukrainian
            ) == .loanword)
    }

    @Test("Heuristic detects diacritic spelling fixes")
    func spellingHeuristic() {
        let edits = TextDiff.edits(original: "Lubie kawe", suggestion: "Lubię kawę")
        let category = MistakeCategory.classify(
            original: "Lubie kawe", suggestion: "Lubię kawę", modelCategory: nil, edits: edits)
        #expect(category == .spelling)
    }

    @Test("Heuristic detects inflection stem changes")
    func inflectionHeuristic() {
        let edits = TextDiff.edits(original: "Wczoraj poszłem do sklepu.", suggestion: "Wczoraj poszedłem do sklepu.")
        let category = MistakeCategory.classify(
            original: "Wczoraj poszłem do sklepu.",
            suggestion: "Wczoraj poszedłem do sklepu.",
            modelCategory: nil,
            edits: edits
        )
        #expect(category == .inflection)
    }

    @Test("Heuristic detects reordered syntax")
    func syntaxHeuristic() {
        let edits = [
            SelectiveEdit(id: 0, originalRange: NSRange(location: 0, length: 5), originalText: "kota", replacement: ""),
            SelectiveEdit(id: 1, originalRange: NSRange(location: 9, length: 0), originalText: "", replacement: "kota"),
        ]
        let category = MistakeCategory.classify(
            original: "kota widziałem",
            suggestion: "widziałem kota",
            modelCategory: nil,
            edits: edits
        )
        #expect(category == .syntax)
    }

    @Test("English category titles, short titles and tips are localized")
    func englishCopy() {
        #expect(MistakeCategory.punctuation.title == "Punctuation")
        #expect(MistakeCategory.spelling.title == "Spelling")
        #expect(MistakeCategory.inflection.title == "Inflection")
        #expect(MistakeCategory.syntax.title == "Syntax")
        #expect(MistakeCategory.style.title == "Style")
        #expect(MistakeCategory.loanword.title == "Loanword")
        #expect(MistakeCategory.loanword.shortTitle == "English / Ukrainian")
        #expect(MistakeCategory.punctuation.tip.contains("Check commas before „że”, „który”"))
        #expect(MistakeCategory.spelling.tip.contains("Watch Polish diacritics and pairs like ó/u, rz/ż, and ch/h."))
        #expect(MistakeCategory.inflection.tip.contains("Match case, gender, and number endings"))
        #expect(MistakeCategory.syntax.tip.contains("Keep word order natural and avoid calques"))
        #expect(MistakeCategory.style.tip.contains("Prefer short, neutral sentences"))
        #expect(MistakeCategory.loanword.tip.contains("Replace English or Ukrainian insertions"))
        for category in MistakeCategory.allCases {
            #expect(!category.title.isEmpty)
            #expect(!category.shortTitle.isEmpty)
            #expect(!category.tip.isEmpty)
        }
    }

    @Test("Heuristic falls back to style for larger rewrites")
    func styleHeuristic() {
        let edits = TextDiff.edits(original: "To jest bardzo dobre", suggestion: "To jest świetne")
        let category = MistakeCategory.classify(
            original: "To jest bardzo dobre",
            suggestion: "To jest świetne",
            modelCategory: nil,
            edits: edits
        )
        #expect(category == .style)
    }
}
