import Foundation
import Testing

@testable import ReedCore

@Suite("AppConfig backward compatibility")
struct ConfigurationTests {
    @Test("Legacy v1 config JSON decodes cleanly without new language or English override keys")
    func legacyV1ConfigDecode() throws {
        let json = """
            {
              "modelID": "custom/polish-model",
              "promptOverride": "Keep neutral tone.",
              "excludedBundleIDs": ["com.example.Excluded"],
              "launchAtLogin": true
            }
            """
        let decoded = try JSONDecoder().decode(AppConfig.self, from: Data(json.utf8))
        #expect(decoded.modelID == "custom/polish-model")
        #expect(decoded.promptOverride == "Keep neutral tone.")
        #expect(decoded.englishPromptOverride == "")
        #expect(decoded.languageMode == .auto)
        #expect(decoded.excludedBundleIDs == ["com.example.Excluded"])
        #expect(decoded.launchAtLogin == true)
    }

    @Test("Unknown languageMode falls back to auto without resetting other fields")
    func unknownLanguageModeFallsBack() throws {
        let json = """
            {
              "modelID": "custom/model-2",
              "promptOverride": "Polish note.",
              "englishPromptOverride": "English note.",
              "languageMode": "futureMode",
              "excludedBundleIDs": ["com.example.App"],
              "launchAtLogin": true
            }
            """
        let decoded = try JSONDecoder().decode(AppConfig.self, from: Data(json.utf8))
        #expect(decoded.modelID == "custom/model-2")
        #expect(decoded.promptOverride == "Polish note.")
        #expect(decoded.englishPromptOverride == "English note.")
        #expect(decoded.languageMode == .auto)
        #expect(decoded.excludedBundleIDs == ["com.example.App"])
        #expect(decoded.launchAtLogin == true)
    }

    @Test("Config round-trips language mode and split prompt overrides")
    func roundTrip() throws {
        let config = AppConfig(
            modelID: "vendor/model",
            promptOverride: "Polish rules",
            englishPromptOverride: "English rules",
            languageMode: .englishOnly,
            excludedBundleIDs: ["com.apple.Terminal"],
            launchAtLogin: true
        )
        let data = try JSONEncoder().encode(config)
        let decoded = try JSONDecoder().decode(AppConfig.self, from: data)
        #expect(decoded == config)
        #expect(decoded.promptOverride(for: .polish) == "Polish rules")
        #expect(decoded.promptOverride(for: .english) == "English rules")
    }
}
