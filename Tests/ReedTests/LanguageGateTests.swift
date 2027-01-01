import Testing

@testable import ReedCore

@Suite("Language Gate")
struct LanguageGateTests {
    @Test("Polish and English sentences pass with foreign words and names")
    func supportedLanguagesPass() {
        let polish = [
            "Wczoraj poszłem do sklepu po chleb.",
            "Nie wiem czy jutro bedzie padac.",
            "Cześć, jak się masz?",
            "Zażółć gęślą jaźń.",
            "To jest zdanie z dwukropkiem: dobry przykład.",
            "Proszę zrobić review tego PR i approve.",
            "Zrób commit i push na branch.",
            "Ten fix jest dobry, ale potrzebuje test.",
            "Dzień dobry, дякую za pomoc.",
            "Proszę, дякую, to ważne.",
            "Jutro mamy ważny meeting w biurze.",
            "Idę dzisiaj do sklepu kupić хліб.",
            "Dzisiaj mam ważne spotkanie z клиентом, дякую i muszę wysłać raport.",
            "Wczoraj poszlem do sklepu i kupilem chleb.",
            "Dam ci auto jutro.",
            "Ten pies głośno szczeka w ogrodzie.",
        ]
        for sentence in polish {
            #expect(LanguageGate.evaluate(sentence) == .allow(.polish), "Expected Polish: \(sentence)")
        }

        let english = [
            "This is a test of the emergency system.",
            "Please review this pull request before merge.",
            "I have ten tasks to finish today. We need to review the changes before the meeting tomorrow.",
            "The team will ship the release after lunch. Please send your feedback by Friday.",
            "Lukasz is my friend and he likes it.",
            "Łukasz is my friend and he likes it.",
            "Please send the invoice to Łukasz by Friday morning.",
            "We need to discuss the budget with Kowalski before Friday.",
            "I think jutro will be a good day for the team.",
            "The beaver built a dam in the river.",
            "She baked three apple pies yesterday.",
            "The new auto policy starts tomorrow.",
            "my nama is maksym",
            "my nmae is maksym",
            "what is your nama my friend?",
            "we are maksym",
            "To go review",
            "let's check: the draft",
            "if we ship: great",
        ]
        for sentence in english {
            #expect(LanguageGate.evaluate(sentence) == .allow(.english), "Expected English: \(sentence)")
        }
    }

    @Test("Short English sentences and single words pass while two letters stay too short")
    func shortEnglishTextPasses() {
        let phrases = [
            "This is a test.",
            "Can you hear me?",
            "I think so.",
            "Let me check.",
            "Good morning.",
            "Save changes",
            "hello",
        ]
        for phrase in phrases {
            #expect(LanguageGate.evaluate(phrase) == .allow(.english), "Expected English: \(phrase)")
        }
        for tiny in ["Ok", "To", "Hi"] {
            #expect(LanguageGate.evaluate(tiny) == .suppress(.tooShort), "Expected tooShort: \(tiny)")
        }
    }

    @Test("Unsupported languages, code fragments and oversized text are suppressed locally")
    func suppressedText() {
        for sentence in [
            "Це дуже добре, дякую за допомогу.",
            "Дякую за review.",
            "Добрий день, як справи?",
            "Добрий день! Я хочу замовити квиток на завтра. Дякую за допомогу.",
        ] {
            #expect(LanguageGate.evaluate(sentence) == .suppress(.pureUkrainian))
        }
        for snippet in [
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
            "def greet(name):",
            "class MyClass:",
            "else:",
        ] {
            #expect(LanguageGate.evaluate(snippet) == .suppress(.code), "Expected code: \(snippet)")
        }
        for other in ["Bonjour le monde", "Guten Morgen"] {
            #expect(LanguageGate.evaluate(other) == .suppress(.noSupportedLanguage))
        }
        #expect(LanguageGate.evaluate("") == .suppress(.empty))
        #expect(LanguageGate.evaluate("   \n") == .suppress(.empty))
        #expect(LanguageGate.evaluate("12345 !!!") == .suppress(.tooShort))
        #expect(
            LanguageGate.evaluate(String(repeating: "a", count: LanguageGate.maxCharacters + 1)) == .suppress(.tooLong))
    }

    @Test("Language mode suppresses disabled languages locally")
    func languageModeFiltering() {
        let polish = "Wczoraj poszłem do sklepu po chleb."
        let english = "Please review this pull request before tomorrow."

        #expect(LanguageGate.evaluate(polish, mode: .auto) == .allow(.polish))
        #expect(LanguageGate.evaluate(english, mode: .auto) == .allow(.english))
        #expect(LanguageGate.evaluate(polish, mode: .polishOnly) == .allow(.polish))
        #expect(LanguageGate.evaluate(english, mode: .polishOnly) == .suppress(.languageDisabled))
        #expect(LanguageGate.evaluate(english, mode: .englishOnly) == .allow(.english))
        #expect(LanguageGate.evaluate(polish, mode: .englishOnly) == .suppress(.languageDisabled))
    }
}
