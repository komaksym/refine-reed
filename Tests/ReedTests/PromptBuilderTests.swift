import Testing

@testable import ReedCore

@Suite("Prompt builder and payload parser")
struct PromptBuilderTests {
    @Test("Default Polish prompt preserves foreign words and enforces English explanations")
    func defaultPolishPrompt() {
        #expect(PromptBuilder.defaultModelID == "google/gemma-4-26b-a4b-it")
        let config = AppConfig()
        #expect(config.modelID == "google/gemma-4-26b-a4b-it")
        let prompt = PromptBuilder.systemPrompt(override: "", language: .polish)
        #expect(prompt.contains("neutral Polish"))
        #expect(prompt.contains("Do NOT translate foreign words into Polish"))
        #expect(!prompt.contains("loanword"))
        #expect(prompt.contains("strictly in English"))
        #expect(prompt.contains("\"suggestion\""))
        #expect(prompt.contains("\"explanation\""))
        #expect(prompt.contains("\"category\""))
    }

    @Test("Default English prompt fixes grammar and calques while preserving dialect and foreign names")
    func defaultEnglishPrompt() {
        let prompt = PromptBuilder.systemPrompt(override: "", language: .english)
        #expect(prompt.contains("English proofreading editor"))
        #expect(prompt.contains("depend from"))
        #expect(prompt.contains("US or UK spelling variety"))
        #expect(prompt.contains("Do NOT translate them into English"))
        #expect(!prompt.contains("loanword"))
        #expect(prompt.contains("strictly in English"))
        #expect(prompt.contains("\"suggestion\""))
    }

    @Test("Prompt overrides apply per language and keep JSON contract")
    func promptOverride() {
        let polishPrompt = PromptBuilder.systemPrompt(override: "  Popraw tylko interpunkcję.  ", language: .polish)
        #expect(polishPrompt.hasPrefix("Popraw tylko interpunkcję."))
        #expect(!polishPrompt.contains("careful Polish proofreading editor"))
        #expect(polishPrompt.contains("\"suggestion\""))

        let englishPrompt = PromptBuilder.systemPrompt(override: "  Keep British spelling.  ", language: .english)
        #expect(englishPrompt.hasPrefix("Keep British spelling."))
        #expect(!englishPrompt.contains("careful English proofreading editor"))
        #expect(englishPrompt.contains("\"suggestion\""))
    }

    @Test("Messages route Polish and English overrides and user prompts separately")
    func messages() {
        let config = AppConfig(
            modelID: "  custom/model  ",
            promptOverride: "Polish override",
            englishPromptOverride: "English override"
        )
        let polishMessages = PromptBuilder.messages(config: config, text: "Lubie kawe", language: .polish)
        #expect(polishMessages.count == 2)
        #expect(polishMessages[0].role == "system")
        #expect(polishMessages[0].content.hasPrefix("Polish override"))
        #expect(polishMessages[1].role == "user")
        #expect(polishMessages[1].content.contains("Popraw poniższy tekst"))
        #expect(polishMessages[1].content.contains("Lubie kawe"))

        let englishMessages = PromptBuilder.messages(config: config, text: "She depend from me.", language: .english)
        #expect(englishMessages.count == 2)
        #expect(englishMessages[0].role == "system")
        #expect(englishMessages[0].content.hasPrefix("English override"))
        #expect(englishMessages[1].role == "user")
        #expect(englishMessages[1].content.contains("Proofread the following text"))
        #expect(englishMessages[1].content.contains("She depend from me."))
        #expect(config.normalizedModelID == "custom/model")
    }

    @Test("Payload parser reads strict JSON, fenced JSON, and prose-wrapped JSON")
    func parserFormats() throws {
        let original = "Lubie kawe"
        let json = #"{"suggestion":"Lubię kawę","explanation":"Poprawiono diakrytyki.","category":"spelling"}"#
        let strict = try SuggestionPayloadParser.parse(json, original: original)
        #expect(strict?.suggestion == "Lubię kawę")
        #expect(strict?.explanation == "Poprawiono diakrytyki.")
        #expect(strict?.category == .spelling)

        let fenced = try SuggestionPayloadParser.parse("```json\n\(json)\n```", original: original)
        #expect(fenced?.suggestion == "Lubię kawę")

        let wrapped = try SuggestionPayloadParser.parse("Oto wynik:\n\(json)\nGotowe.", original: original)
        #expect(wrapped?.suggestion == "Lubię kawę")
    }

    @Test("Parser handles unchanged, missing fields, why alias, and invalid JSON")
    func parserEdgeCases() throws {
        let unchanged = try SuggestionPayloadParser.parse(
            #"{"suggestion":"Lubie kawe","explanation":"Bez zmian.","category":"spelling"}"#,
            original: "Lubie kawe"
        )
        #expect(unchanged == nil)

        let empty = try SuggestionPayloadParser.parse(
            #"{"suggestion":"   ","explanation":"","category":"spelling"}"#,
            original: "Lubie kawe"
        )
        #expect(empty == nil)

        let alias = try SuggestionPayloadParser.parse(
            #"{"suggestion":"Lubię kawę","why":"Krótko.","category":"English/Ukrainian loanword"}"#,
            original: "Lubie kawe"
        )
        #expect(alias?.explanation == "Krótko.")
        #expect(alias?.category == .loanword)

        let noCategory = try SuggestionPayloadParser.parse(
            #"{"suggestion":"Lubię kawę","explanation":"Krótko."}"#,
            original: "Lubie kawe"
        )
        #expect(noCategory?.category == nil)

        let englishFallback = try SuggestionPayloadParser.parse(
            #"{"suggestion":"She depends on me."}"#,
            original: "She depend from me.",
            language: .english
        )
        #expect(englishFallback?.explanation == "Clear, natural English.")

        #expect(throws: WatcherError.self) {
            _ = try SuggestionPayloadParser.parse("To nie jest JSON", original: "Lubie kawe")
        }
        #expect(throws: WatcherError.self) {
            _ = try SuggestionPayloadParser.parse(#"{"explanation":"Brak sugestii"}"#, original: "Lubie kawe")
        }
    }
}
