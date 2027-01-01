import Foundation
import Testing

@testable import ReedCore

@Suite("AppConfig backward compatibility")
struct ConfigurationTests {
    @Test("Legacy config decodes with defaults and round-trips language and prompt overrides")
    func legacyDecodeAndRoundTrip() throws {
        let legacy = """
            {
              "modelID": "custom/polish-model",
              "promptOverride": "Keep neutral tone.",
              "excludedBundleIDs": ["com.example.Excluded"],
              "launchAtLogin": true
            }
            """
        let decoded = try JSONDecoder().decode(AppConfig.self, from: Data(legacy.utf8))
        #expect(decoded.modelID == "custom/polish-model")
        #expect(decoded.promptOverride == "Keep neutral tone.")
        #expect(decoded.englishPromptOverride == "")
        #expect(decoded.languageMode == .auto)
        #expect(decoded.excludedBundleIDs == ["com.example.Excluded"])
        #expect(decoded.launchAtLogin == true)

        let unknownMode = """
            {
              "modelID": "custom/model-2",
              "promptOverride": "Polish note.",
              "englishPromptOverride": "English note.",
              "languageMode": "futureMode",
              "excludedBundleIDs": ["com.example.App"],
              "launchAtLogin": true
            }
            """
        let fallback = try JSONDecoder().decode(AppConfig.self, from: Data(unknownMode.utf8))
        #expect(fallback.modelID == "custom/model-2")
        #expect(fallback.languageMode == .auto)
        #expect(fallback.excludedBundleIDs == ["com.example.App"])
        #expect(fallback.launchAtLogin == true)

        let config = AppConfig(
            modelID: "vendor/model",
            promptOverride: "Polish rules",
            englishPromptOverride: "English rules",
            languageMode: .englishOnly,
            excludedBundleIDs: ["com.apple.Terminal"],
            launchAtLogin: true
        )
        let roundTripped = try JSONDecoder().decode(AppConfig.self, from: JSONEncoder().encode(config))
        #expect(roundTripped == config)
        #expect(roundTripped.promptOverride(for: .polish) == "Polish rules")
        #expect(roundTripped.promptOverride(for: .english) == "English rules")
    }
}
