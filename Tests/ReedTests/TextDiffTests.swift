import Foundation
import Testing

@testable import ReedCore

@Suite("Text diff and selective edits")
struct TextDiffTests {
    @Test("Diff produces selective word edits and round-trips")
    func selectiveWordEdits() {
        let original = "Lubie kawe"
        let suggestion = "Lubię kawę"
        let edits = TextDiff.edits(original: original, suggestion: suggestion)
        #expect(edits.count == 2)
        #expect(edits[0].id == 0)
        #expect(edits[0].originalRange == NSRange(location: 0, length: 5))
        #expect(edits[0].originalText == "Lubie")
        #expect(edits[0].replacement == "Lubię")
        #expect(edits[1].id == 1)
        #expect(edits[1].originalRange == NSRange(location: 6, length: 4))
        #expect(edits[1].originalText == "kawe")
        #expect(edits[1].replacement == "kawę")
        #expect(TextDiff.apply(edits: edits, to: original) == suggestion)

        let partial = TextDiff.apply(edits: [edits[0]], to: original)
        #expect(partial == "Lubię kawe")
    }

    @Test("Segments reconstruct both sides of the diff")
    func segmentsReconstruct() {
        let original = "Wczoraj poszłem do sklepu."
        let suggestion = "Wczoraj poszedłem do sklepu."
        let segments = TextDiff.segments(original: original, suggestion: suggestion)

        let left = segments.compactMap { segment -> String? in
            switch segment {
            case .equal(let text), .removed(let text): return text
            case .inserted: return nil
            }
        }.joined()
        let right = segments.compactMap { segment -> String? in
            switch segment {
            case .equal(let text), .inserted(let text): return text
            case .removed: return nil
            }
        }.joined()
        #expect(left == original)
        #expect(right == suggestion)
        #expect(segments.contains(.removed("poszłem")))
        #expect(segments.contains(.inserted("poszedłem")))
    }

    @Test("Caret mapping follows applied edits")
    func caretMapping() {
        let original = "Wczoraj poszłem do sklepu."
        let suggestion = "Wczoraj poszedłem do sklepu."
        let edits = TextDiff.edits(original: original, suggestion: suggestion)
        #expect(edits.count == 1)

        let atEnd = TextDiff.applyChange(
            edits: edits,
            to: original,
            selection: NSRange(location: original.utf16.count, length: 0)
        )
        #expect(atEnd?.text == suggestion)
        #expect(atEnd?.selection == NSRange(location: suggestion.utf16.count, length: 0))

        let beforeEdit = TextDiff.applyChange(
            edits: edits,
            to: original,
            selection: NSRange(location: 7, length: 0)
        )
        #expect(beforeEdit?.selection == NSRange(location: 7, length: 0))

        let atEditStart = TextDiff.applyChange(
            edits: edits,
            to: original,
            selection: NSRange(location: 8, length: 0)
        )
        #expect(atEditStart?.selection == NSRange(location: 10, length: 0))
    }

    @Test("UTF-16 ranges stay correct with emoji and Polish letters")
    func utf16Ranges() {
        let original = "Idę 😀 do domu"
        let suggestion = "Idę 😀 do domu."
        let edits = TextDiff.edits(original: original, suggestion: suggestion)
        #expect(edits.count == 1)
        #expect(edits[0].originalRange == NSRange(location: original.utf16.count, length: 0))
        #expect(edits[0].replacement == ".")
        let applied = TextDiff.applyChange(
            edits: edits,
            to: original,
            selection: NSRange(location: original.utf16.count, length: 0)
        )
        #expect(applied?.text == suggestion)
        #expect(applied?.selection == NSRange(location: suggestion.utf16.count, length: 0))

        for sample in ["Zażółć gęślą jaźń.", "Dzień dobry 😀", "  spacje\t\ntablice  "] {
            #expect(TextDiff.tokenize(sample).joined() == sample)
        }
    }

    @Test("Punctuation and whitespace edits are precise")
    func punctuationAndWhitespace() {
        let punctuation = TextDiff.edits(original: "To jest dobrze", suggestion: "To jest dobrze.")
        #expect(punctuation.count == 1)
        #expect(punctuation[0].originalRange == NSRange(location: 14, length: 0))
        #expect(punctuation[0].replacement == ".")
        #expect(TextDiff.apply(edits: punctuation, to: "To jest dobrze") == "To jest dobrze.")

        let spacing = TextDiff.edits(original: "a  b", suggestion: "a b")
        #expect(spacing.count == 1)
        #expect(spacing[0].originalText == "  ")
        #expect(spacing[0].replacement == " ")
        #expect(TextDiff.apply(edits: spacing, to: "a  b") == "a b")
    }

    @Test("Identical text yields no edits and empty application fails")
    func identicalAndInvalid() {
        #expect(TextDiff.edits(original: "Ten sam tekst", suggestion: "Ten sam tekst").isEmpty)
        #expect(TextDiff.segments(original: "Ten sam tekst", suggestion: "Ten sam tekst") == [.equal("Ten sam tekst")])
        #expect(TextDiff.applyChange(edits: [], to: "Ten sam tekst", selection: NSRange(location: 0, length: 0)) == nil)
    }

    @Test("Overlapping or out-of-bounds edits are rejected")
    func invalidEditsRejected() {
        let original = "Lubie kawe"
        let first = SelectiveEdit(
            id: 0, originalRange: NSRange(location: 0, length: 5), originalText: "Lubie", replacement: "Lubię")
        let overlapping = SelectiveEdit(
            id: 1, originalRange: NSRange(location: 3, length: 4), originalText: "ie k", replacement: "x")
        #expect(
            TextDiff.applyChange(edits: [first, overlapping], to: original, selection: NSRange(location: 0, length: 0))
                == nil)

        let outOfBounds = SelectiveEdit(
            id: 2, originalRange: NSRange(location: 9, length: 5), originalText: "kawe", replacement: "kawę")
        #expect(
            TextDiff.applyChange(edits: [outOfBounds], to: original, selection: NSRange(location: 0, length: 0)) == nil)
    }

    @Test("Empty original and insertions")
    func insertionOnly() {
        let edits = TextDiff.edits(original: "", suggestion: "Nowy tekst")
        #expect(edits.count == 1)
        #expect(edits[0].originalRange == NSRange(location: 0, length: 0))
        #expect(edits[0].replacement == "Nowy tekst")
        #expect(TextDiff.apply(edits: edits, to: "") == "Nowy tekst")
    }
}
