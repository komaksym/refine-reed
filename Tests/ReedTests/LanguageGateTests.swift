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

    @Test("Polish sentences with foreign insertions pass as Polish without translation routing")
    func polishWithForeignInsertionsPassesAsPolish() {
        #expect(LanguageGate.evaluate("Proszę zrobić review tego PR i approve.") == .allow(.polish))
        #expect(LanguageGate.evaluate("Zrób commit i push na branch.") == .allow(.polish))
        #expect(LanguageGate.evaluate("Ten fix jest dobry, ale potrzebuje test.") == .allow(.polish))
        #expect(LanguageGate.evaluate("Dzień dobry, дякую za pomoc.") == .allow(.polish))
        #expect(LanguageGate.evaluate("Proszę, дякую, to ważne.") == .allow(.polish))
    }

    @Test("Pure English passes as English")
    func pureEnglishPasses() {
        #expect(LanguageGate.evaluate("This is a test of the emergency system.") == .allow(.english))
        #expect(LanguageGate.evaluate("Lukasz is my friend and he likes it.") == .allow(.english))
        #expect(LanguageGate.evaluate("Łukasz is my friend and he likes it.") == .allow(.english))
        #expect(LanguageGate.evaluate("Please review this pull request before merge.") == .allow(.english))
    }

    @Test("Pure Ukrainian is suppressed locally")
    func pureUkrainianSuppressed() {
        #expect(LanguageGate.evaluate("Це дуже добре, дякую за допомогу.") == .suppress(.pureUkrainian))
        #expect(LanguageGate.evaluate("Дякую за review.") == .suppress(.pureUkrainian))
        #expect(LanguageGate.evaluate("Добрий день, як справи?") == .suppress(.pureUkrainian))
    }

    @Test("Multi-sentence pure English paragraphs pass as English")
    func pureEnglishParagraphsPass() {
        let paragraph = [
            "I have ten tasks to finish today.",
            "We need to review the changes before the meeting tomorrow.",
            "Please send your feedback by Friday.",
            "The team will ship the release after lunch.",
        ].joined(separator: " ")
        #expect(LanguageGate.evaluate(paragraph) == .allow(.english))

        let narrative = [
            "Yesterday I went to the store and bought bread.",
            "Then I came home and made coffee.",
            "I think this looks good.",
        ].joined(separator: " ")
        #expect(LanguageGate.evaluate(narrative) == .allow(.english))
    }

    @Test("Short English sentences with three or more words pass")
    func shortEnglishSentencesPass() {
        let sentences = [
            "I think this looks good.",
            "Can we ship this today?",
            "Let's check the logs and fix the bug.",
            "I thinks this look gud and we can ship it tomorow.",
        ]
        for sentence in sentences {
            #expect(LanguageGate.evaluate(sentence) == .allow(.english), "Expected English: \(sentence)")
        }
    }

    @Test("English with one Polish name or word passes as English")
    func mostlyEnglishPassesAsEnglish() {
        #expect(
            LanguageGate.evaluate("Please send the invoice to Łukasz by Friday morning.") == .allow(.english)
        )
        #expect(
            LanguageGate.evaluate("Send the invoice to Łukasz") == .allow(.english)
        )
        #expect(
            LanguageGate.evaluate("We need to discuss the budget with Kowalski before Friday.") == .allow(.english)
        )
        #expect(
            LanguageGate.evaluate("I think jutro will be a good day for the team.") == .allow(.english)
        )
    }

    @Test("English UI labels and fragments under three words or twelve letters stay silent")
    func shortEnglishLabelsSuppressed() {
        let labels = [
            "Save changes",
            "Open Settings",
            "Cancel",
            "Log in now",
            "Add to cart",
            "Go home.",
            "I am ok.",
            "Hi there you!",
        ]
        for label in labels {
            #expect(!LanguageGate.evaluate(label).isAllowed, "Expected suppressed: \(label)")
        }
        for label in ["Save changes", "Log in now", "I am ok.", "Hi there you!"] {
            #expect(LanguageGate.evaluate(label) == .suppress(.tooShort), "Expected tooShort: \(label)")
        }
    }

    @Test("Homographs break ties using context and recognizer instead of dropping tokens")
    func homographTieBreaking() {
        #expect(LanguageGate.evaluate("Dam ci auto jutro.") == .allow(.polish))
        #expect(LanguageGate.evaluate("Ten pies głośno szczeka w ogrodzie.") == .allow(.polish))
        #expect(LanguageGate.evaluate("The beaver built a dam in the river.") == .allow(.english))
        #expect(LanguageGate.evaluate("She baked three apple pies yesterday.") == .allow(.english))
        #expect(LanguageGate.evaluate("The new auto policy starts tomorrow.") == .allow(.english))
    }

    @Test("Corroborated English function words override homograph ambiguity without weakening suppression")
    func corroboratedEnglishFunctionWords() {
        #expect(LanguageGate.evaluate("my nama is maksym") == .allow(.english))
        #expect(LanguageGate.evaluate("my nmae is maksym") == .allow(.english))
        #expect(LanguageGate.evaluate("what is your nama my friend?") == .allow(.english))
        #expect(LanguageGate.evaluate("we are maksym") == .suppress(.tooShort))
        #expect(LanguageGate.evaluate("To go review") == .suppress(.tooShort))
        #expect(LanguageGate.evaluate("Bonjour le monde") == .suppress(.noSupportedLanguage))
        #expect(LanguageGate.evaluate("Це дуже добре, дякую за допомогу.") == .suppress(.pureUkrainian))
        #expect(LanguageGate.evaluate("let x = 10") == .suppress(.code))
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

    @Test("Multi-sentence pure Ukrainian is suppressed locally")
    func pureUkrainianParagraphSuppressed() {
        let paragraph = [
            "Добрий день!",
            "Я хочу замовити квиток на завтра.",
            "Дякую за допомогу.",
        ].joined(separator: " ")
        #expect(LanguageGate.evaluate(paragraph) == .suppress(.pureUkrainian))
    }

    @Test("Predominantly Polish sentences with stray English words pass as Polish")
    func polishWithStrayEnglishPasses() {
        let sentences = [
            "Jutro mamy ważny meeting w biurze.",
            "Muszę jeszcze zdeployować ten feature przed weekendem.",
            "Wczoraj kupiłem nowy laptop ale nie wiem jak go skonfigurować.",
            "To jest bardzo ważne, ale mam problem z deadline.",
        ]
        for sentence in sentences {
            #expect(LanguageGate.evaluate(sentence) == .allow(.polish))
        }
    }

    @Test("Predominantly Polish sentences with stray Ukrainian words pass as Polish")
    func polishWithStrayUkrainianPasses() {
        let sentences = [
            "Idę dzisiaj do sklepu kupić хліб.",
            "Dzisiaj mam ważne spotkanie z клиентом i muszę wysłać raport.",
            "Dzisiaj mam ważne spotkanie z клиентом, дякую i muszę wysłać raport.",
        ]
        for sentence in sentences {
            #expect(LanguageGate.evaluate(sentence) == .allow(.polish))
        }
    }

    @Test("Predominantly Polish text without diacritics passes")
    func polishWithoutDiacriticsPasses() {
        #expect(LanguageGate.evaluate("Wczoraj poszlem do sklepu i kupilem chleb.") == .allow(.polish))
    }

    @Test("Code and shell fragments are suppressed locally while English prose with colons passes")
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
            "def greet(name):",
            "class MyClass:",
            "else:",
        ]
        for snippet in snippets {
            #expect(LanguageGate.evaluate(snippet) == .suppress(.code), "Expected code: \(snippet)")
        }
        #expect(!LanguageGate.looksLikeCode("Proszę sprawdzić: czy to działa?"))
        #expect(!LanguageGate.looksLikeCode("To jest zwykłe zdanie. Drugie zdanie!"))
        #expect(!LanguageGate.looksLikeCode("let's check: the draft"))
        #expect(!LanguageGate.looksLikeCode("if we ship: great"))
        #expect(LanguageGate.evaluate("let's check: the draft") == .allow(.english))
        #expect(LanguageGate.evaluate("if we ship: great") == .allow(.english))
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

    @Test("Other Latin text without Polish or English signal is suppressed")
    func otherLatinSuppressed() {
        #expect(LanguageGate.evaluate("Bonjour le monde") == .suppress(.noSupportedLanguage))
        #expect(LanguageGate.evaluate("Guten Morgen") == .suppress(.noSupportedLanguage))
        #expect(LanguageGate.evaluate("12345 !!!") == .suppress(.tooShort))
    }
}
