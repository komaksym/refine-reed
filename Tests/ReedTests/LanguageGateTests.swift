import Testing

@testable import ReedCore

@Suite("Language Gate")
struct LanguageGateTests {
    @Test("Polish sentences pass as Polish")
    func polishPasses() {
        #expect(LanguageGate.evaluate("Wczoraj poszłem do sklepu po chleb.") == .allow(.polish))
        #expect(LanguageGate.evaluate("Nie wiem czy jutro bedzie padac.") == .allow(.polish))
        #expect(LanguageGate.evaluate("Cześć, jak się masz?") == .allow(.polish))
        #expect(LanguageGate.evaluate("Zażółć gęślą jaźń.") == .allow(.polish))
        #expect(LanguageGate.evaluate("To jest zdanie z dwukropkiem: dobry przykład.") == .allow(.polish))
    }

    @Test("Code-switched Polish with English insertions passes")
    func polishWithEnglishInsertionPasses() {
        #expect(LanguageGate.evaluate("Proszę zrobić review tego PR i approve.") == .allow(.codeSwitchedPolish))
        #expect(LanguageGate.evaluate("Zrób commit i push na branch.") == .allow(.codeSwitchedPolish))
        #expect(LanguageGate.evaluate("Ten fix jest dobry, ale potrzebuje test.") == .allow(.codeSwitchedPolish))
    }

    @Test("Code-switched Polish with Ukrainian insertions passes")
    func polishWithUkrainianInsertionPasses() {
        #expect(LanguageGate.evaluate("Dzień dobry, дякую za pomoc.") == .allow(.codeSwitchedPolish))
        #expect(LanguageGate.evaluate("Proszę, дякую, to ważne.") == .allow(.codeSwitchedPolish))
    }

    @Test("Pure English is suppressed locally")
    func pureEnglishSuppressed() {
        #expect(LanguageGate.evaluate("This is a test of the emergency system.") == .suppress(.pureEnglish))
        #expect(LanguageGate.evaluate("Lukasz is my friend and he likes it.") == .suppress(.pureEnglish))
        #expect(LanguageGate.evaluate("Łukasz is my friend and he likes it.") == .suppress(.pureEnglish))
        #expect(LanguageGate.evaluate("Please review this pull request before merge.") == .suppress(.pureEnglish))
    }

    @Test("Pure Ukrainian is suppressed locally")
    func pureUkrainianSuppressed() {
        #expect(LanguageGate.evaluate("Це дуже добре, дякую за допомогу.") == .suppress(.pureUkrainian))
        #expect(LanguageGate.evaluate("Дякую за review.") == .suppress(.pureUkrainian))
        #expect(LanguageGate.evaluate("Добрий день, як справи?") == .suppress(.pureUkrainian))
    }

    @Test("Code and shell fragments are suppressed locally")
    func codeSuppressed() {
        let snippets = [
            "func greet() { print(\"hello\") }",
            "let x = 10",
            "const value = { id: 1 };",
            "SELECT * FROM users WHERE id = 1;",
            "import Foundation\nstruct Foo {}",
            "https://example.com/api?x=1",
            "npm install left-pad",
            "<div class=\"card\">Hello</div>",
            "camelCaseIdentifier",
            "snake_case_identifier",
            "if (x) { return x; }",
            "```swift\nlet a = 1\n```",
        ]
        for snippet in snippets {
            #expect(LanguageGate.evaluate(snippet) == .suppress(.code), "Expected code: \(snippet)")
        }
        #expect(!LanguageGate.looksLikeCode("Proszę sprawdzić: czy to działa?"))
        #expect(!LanguageGate.looksLikeCode("To jest zwykłe zdanie. Drugie zdanie!"))
    }

    @Test("Short, empty and oversized text is suppressed")
    func lengthLimits() {
        #expect(LanguageGate.evaluate("") == .suppress(.empty))
        #expect(LanguageGate.evaluate("   \n") == .suppress(.empty))
        #expect(LanguageGate.evaluate("Ok") == .suppress(.tooShort))
        #expect(LanguageGate.evaluate("To") == .suppress(.tooShort))
        #expect(
            LanguageGate.evaluate(String(repeating: "a", count: LanguageGate.maxCharacters + 1)) == .suppress(.tooLong))
    }

    @Test("Other Latin text without Polish signal is suppressed")
    func otherLatinSuppressed() {
        #expect(LanguageGate.evaluate("Bonjour le monde") == .suppress(.noPolishSignal))
        #expect(LanguageGate.evaluate("Guten Morgen") == .suppress(.noPolishSignal))
        #expect(LanguageGate.evaluate("12345 !!!") == .suppress(.tooShort))
    }
}
