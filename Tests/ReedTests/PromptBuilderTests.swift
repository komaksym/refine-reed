import Testing

@testable import ReedCore

@Suite("Prompt builder and payload parser")
struct PromptBuilderTests {
    @Test("Default prompt carries Polish rules and JSON contract")
    func defaultPrompt() {
        #expect(PromptBuilder.defaultModelID == "google/gemma-4-26b-a4b-it")
        let config = AppConfig()
        #expect(config.modelID == "google/gemma-4-26b-a4b-it")
        let prompt = PromptBuilder.systemPrompt(override: "")
        #expect(prompt.contains("neutral Polish"))
        #expect(prompt.contains("English or Ukrainian"))
        #expect(prompt.contains("NEVER translate it into Polish"))
        #expect(prompt.contains("return the input unchanged with no edits"))
        #expect(prompt.contains("Only correct predominantly Polish text"))
        #expect(prompt.contains("\"suggestion\""))
        #expect(prompt.contains("\"explanation\""))
        #expect(prompt.contains("\"category\""))
    }

    @Test("Prompt override replaces instructions but keeps JSON contract")
    func promptOverride() {
        let prompt = PromptBuilder.systemPrompt(override: "  Popraw tylko interpunkcję.  ")
        #expect(prompt.hasPrefix("Popraw tylko interpunkcję."))
        #expect(!prompt.contains("careful Polish proofreading editor"))
        #expect(prompt.contains("\"suggestion\""))
    }

    @Test("Messages carry system prompt and user text")
    func messages() {
        let config = AppConfig(modelID: "  custom/model  ", promptOverride: "My prompt")
        let messages = PromptBuilder.messages(config: config, text: "Lubie kawe")
        #expect(messages.count == 2)
        #expect(messages[0].role == "system")
        #expect(messages[0].content.hasPrefix("My prompt"))
        #expect(messages[1].role == "user")
        #expect(messages[1].content.contains("Lubie kawe"))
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

        #expect(throws: WatcherError.self) {
            _ = try SuggestionPayloadParser.parse("To nie jest JSON", original: "Lubie kawe")
        }
        #expect(throws: WatcherError.self) {
            _ = try SuggestionPayloadParser.parse(#"{"explanation":"Brak sugestii"}"#, original: "Lubie kawe")
        }
    }
}
