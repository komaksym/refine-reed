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

    @Test("Fallback never classifies new edits as loanword")
    func fallbackNeverClassifiesLoanword() {
        let english = TextDiff.edits(original: "Zrób review tego", suggestion: "Zrób przegląd tego")
        #expect(
            MistakeCategory.classify(
                original: "Zrób review tego",
                suggestion: "Zrób przegląd tego",
                modelCategory: nil,
                edits: english,
                language: .polish
            ) != .loanword
        )

        let ukrainian = TextDiff.edits(original: "Dzień dobry дякую", suggestion: "Dzień dobry, dziękuję")
        #expect(
            MistakeCategory.classify(
                original: "Dzień dobry дякую",
                suggestion: "Dzień dobry, dziękuję",
                modelCategory: nil,
                edits: ukrainian,
                language: .polish
            ) != .loanword
        )

        let englishText = TextDiff.edits(
            original: "I depend from him",
            suggestion: "I depend on him"
        )
        #expect(
            MistakeCategory.classify(
                original: "I depend from him",
                suggestion: "I depend on him",
                modelCategory: nil,
                edits: englishText,
                language: .english
            ) != .loanword
        )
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

    @Test("Category titles, short titles and tips adapt to Polish and English")
    func languageAwareCopy() {
        #expect(MistakeCategory.punctuation.title(for: .polish) == "Punctuation")
        #expect(MistakeCategory.spelling.title(for: .polish) == "Spelling")
        #expect(MistakeCategory.inflection.title(for: .polish) == "Inflection")
        #expect(MistakeCategory.inflection.shortTitle(for: .polish) == "Inflection")
        #expect(MistakeCategory.inflection.title(for: .english) == "Grammar")
        #expect(MistakeCategory.inflection.shortTitle(for: .english) == "Grammar")
        #expect(MistakeCategory.inflection.displayTitle(for: .all) == "Grammar / Inflection")
        #expect(MistakeCategory.syntax.title(for: .english) == "Syntax")
        #expect(MistakeCategory.style.title(for: .english) == "Style")
        #expect(MistakeCategory.loanword.title == "Loanword")
        #expect(MistakeCategory.loanword.shortTitle == "English / Ukrainian")
        #expect(MistakeCategory.punctuation.tip(for: .polish).contains("Check commas before \"że\", \"który\""))
        #expect(MistakeCategory.spelling.tip(for: .polish).contains("Polish diacritics"))
        #expect(MistakeCategory.inflection.tip(for: .polish).contains("Match case, gender, and number endings"))
        #expect(MistakeCategory.inflection.tip(for: .english).contains("articles"))
        #expect(MistakeCategory.syntax.tip(for: .english).contains("calques from Polish"))
        #expect(MistakeCategory.spelling.tip(for: .english).contains("US or UK"))
        #expect(MistakeCategory.loanword.tip(for: .polish).contains("Legacy category"))
        for category in MistakeCategory.allCases {
            #expect(!category.title(for: .polish).isEmpty)
            #expect(!category.title(for: .english).isEmpty)
            #expect(!category.shortTitle(for: .polish).isEmpty)
            #expect(!category.shortTitle(for: .english).isEmpty)
            #expect(!category.tip(for: .polish).isEmpty)
            #expect(!category.tip(for: .english).isEmpty)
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
