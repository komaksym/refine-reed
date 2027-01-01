import Foundation

public struct PromptBuilder {
    public static let defaultModelID = "google/gemma-4-26b-a4b-it"

    public static let defaultPolishInstructions = """
        You are a careful Polish proofreading editor. Proofread the user's text into natural, neutral Polish.
        Fix grammar, spelling, punctuation, inflection, syntax, and naturalness.
        Keep foreign names, borrowed technical terms, and intentional foreign words intact. Do NOT translate foreign words into Polish.
        If the input is predominantly non-Polish, return the input unchanged with no edits.
        Preserve the author's meaning, tone, numbers, and formatting exactly, including blank lines, line breaks, list markers, indentation, Markdown, and links. Never collapse or remove empty lines. Never answer questions, add facts, or remove content.
        """

    public static let defaultEnglishInstructions = """
        You are a careful English proofreading editor. Proofread the user's English text cleanly.
        Fix grammar, spelling, punctuation, and clear non-native calques (missing articles, wrong prepositions such as "depend from", and unnatural word order).
        Preserve the author's tone and existing US or UK spelling variety. Avoid noisy stylistic rewrites.
        Keep foreign names, proper nouns, and intentional foreign terms intact. Do NOT translate them into English.
        If the input is predominantly non-English, return the input unchanged with no edits.
        Preserve the author's meaning, tone, numbers, and formatting exactly, including blank lines, line breaks, list markers, indentation, Markdown, and links. Never collapse or remove empty lines. Never answer questions, add facts, or remove content.
        """

    public static let defaultInstructions = defaultPolishInstructions

    public static func defaultInstructions(for language: ProofreadingLanguage) -> String {
        switch language {
        case .polish: return defaultPolishInstructions
        case .english: return defaultEnglishInstructions
        }
    }

    public static func outputContract(for language: ProofreadingLanguage = .polish) -> String {
        let languageName = language.title
        return """
            Return ONLY one JSON object with no markdown fences and no extra text.
            The object must have exactly these keys:
            {"suggestion": "<full corrected \(languageName) text>", "explanation": "<one or two short sentences in English explaining the change>", "category": "punctuation|spelling|inflection|syntax|style"}
            Write "explanation" strictly in English for both Polish and English sentences.
            If the text is already correct, return the original text unchanged as "suggestion".
            """
    }

    public static func fallbackExplanation(for language: ProofreadingLanguage) -> String {
        switch language {
        case .polish: return "Natural, neutral Polish."
        case .english: return "Clear, natural English."
        }
    }

    public static func systemPrompt(
        override: String,
        language: ProofreadingLanguage = .polish
    ) -> String {
        let trimmed = override.trimmingCharacters(in: .whitespacesAndNewlines)
        let instructions = trimmed.isEmpty ? defaultInstructions(for: language) : trimmed
        return instructions + "\n\n" + outputContract(for: language)
    }

    public static func userMessage(
        text: String,
        language: ProofreadingLanguage = .polish
    ) -> String {
        switch language {
        case .polish:
            return "Popraw poniższy tekst i zwróć wyłącznie JSON zgodny z kontraktem:\n\n\(text)"
        case .english:
            return "Proofread the following text and return only JSON matching the contract:\n\n\(text)"
        }
    }

    public static func messages(
        config: AppConfig,
        text: String,
        language: ProofreadingLanguage = .polish
    ) -> [ChatMessage] {
        [
            ChatMessage(
                role: "system",
                content: systemPrompt(override: config.promptOverride(for: language), language: language)
            ),
            ChatMessage(role: "user", content: userMessage(text: text, language: language)),
        ]
    }
}

public struct ChatMessage: Codable, Equatable, Sendable {
    public let role: String
    public let content: String

    public init(role: String, content: String) {
        self.role = role
        self.content = content
    }
}

public enum SuggestionPayloadParser {
    private struct PayloadDTO: Decodable {
        let suggestion: String?
        let explanation: String?
        let why: String?
        let category: String?
    }

    public static func parse(
        _ content: String,
        original: String,
        language: ProofreadingLanguage = .polish
    ) throws -> SuggestionPayload? {
        let cleaned = extractJSONObject(from: stripFence(content))
        guard let data = cleaned.data(using: .utf8) else {
            throw WatcherError.invalidResponse("The model reply was not UTF-8 text.")
        }
        let dto: PayloadDTO
        do {
            dto = try JSONDecoder().decode(PayloadDTO.self, from: data)
        } catch {
            throw WatcherError.invalidResponse("The model reply was not valid JSON.")
        }
        guard let suggestion = dto.suggestion else {
            throw WatcherError.invalidResponse("The model reply had no suggestion.")
        }
        let trimmedSuggestion = suggestion.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedSuggestion.isEmpty { return nil }
        if trimmedSuggestion == original.trimmingCharacters(in: .whitespacesAndNewlines) { return nil }

        let rawExplanation = (dto.explanation ?? dto.why ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let explanation =
            rawExplanation.isEmpty ? PromptBuilder.fallbackExplanation(for: language) : rawExplanation
        return SuggestionPayload(
            suggestion: suggestion,
            explanation: explanation,
            category: MistakeCategory.parse(dto.category)
        )
    }

    private static func stripFence(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("```") {
            if let newline = text.firstIndex(of: "\n") {
                text = String(text[text.index(after: newline)...])
            } else {
                text = String(text.dropFirst(3))
            }
            if let fence = text.range(of: "```", options: .backwards) {
                text = String(text[..<fence.lowerBound])
            }
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func extractJSONObject(from raw: String) -> String {
        guard let first = raw.firstIndex(of: "{"), let last = raw.lastIndex(of: "}"), first <= last else {
            return raw
        }
        return String(raw[first...last])
    }
}
