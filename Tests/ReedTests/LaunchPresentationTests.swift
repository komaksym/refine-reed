import Testing

@testable import ReedKit

@Suite("Launch and reopen window presentation")
struct LaunchPresentationTests {
    @Test("Launch requires setup until Accessibility is trusted and an API key exists")
    func launchRequiresSetup() {
        #expect(LaunchPresentation.needsSetup(accessibilityTrusted: false, hasAPIKey: false))
        #expect(LaunchPresentation.needsSetup(accessibilityTrusted: false, hasAPIKey: true))
        #expect(LaunchPresentation.needsSetup(accessibilityTrusted: true, hasAPIKey: false))
        #expect(!LaunchPresentation.needsSetup(accessibilityTrusted: true, hasAPIKey: true))

        #expect(LaunchPresentation.initialSection(accessibilityTrusted: false, hasAPIKey: false) == .settings)
        #expect(LaunchPresentation.initialSection(accessibilityTrusted: false, hasAPIKey: true) == .settings)
        #expect(LaunchPresentation.initialSection(accessibilityTrusted: true, hasAPIKey: false) == .settings)
    }

    @Test("Launch opens Insights only when Accessibility and the API key are ready")
    func launchReadyOpensInsights() {
        #expect(LaunchPresentation.initialSection(accessibilityTrusted: true, hasAPIKey: true) == .insights)
    }

    @Test("Reopen shows Settings during setup and preserves the current section when ready")
    func reopenSectionSelection() {
        for section in AppSection.allCases {
            #expect(
                LaunchPresentation.reopenSection(
                    accessibilityTrusted: false,
                    hasAPIKey: true,
                    currentSection: section
                ) == .settings
            )
            #expect(
                LaunchPresentation.reopenSection(
                    accessibilityTrusted: true,
                    hasAPIKey: false,
                    currentSection: section
                ) == .settings
            )
            #expect(
                LaunchPresentation.reopenSection(
                    accessibilityTrusted: true,
                    hasAPIKey: true,
                    currentSection: section
                ) == section
            )
        }
    }

    @Test("First launch prompts for Accessibility unless the skip flag is set")
    func accessibilityPromptPolicy() {
        #expect(LaunchPresentation.shouldPromptForAccessibility(accessibilityTrusted: false, environment: [:]))
        #expect(
            !LaunchPresentation.shouldPromptForAccessibility(
                accessibilityTrusted: false,
                environment: ["REED_SKIP_AX_PROMPT": "1"]
            )
        )
        #expect(!LaunchPresentation.shouldPromptForAccessibility(accessibilityTrusted: true, environment: [:]))
        #expect(
            !LaunchPresentation.shouldPromptForAccessibility(
                accessibilityTrusted: true,
                environment: ["REED_SKIP_AX_PROMPT": "1"]
            )
        )
    }

    @Test("LaunchServices verification environment skips login-item registration")
    func loginItemSkipPolicy() {
        #expect(LaunchPresentation.shouldRegisterLoginItem(isProbe: false, environment: [:]))
        #expect(!LaunchPresentation.shouldRegisterLoginItem(isProbe: true, environment: [:]))
        #expect(
            !LaunchPresentation.shouldRegisterLoginItem(
                isProbe: false,
                environment: ["REED_SKIP_LOGIN_ITEM": "1"]
            )
        )
    }

    @Test("Packaged verifier can force untrusted state only in hosted CI")
    func forcedUntrustedTestGate() {
        let hosted = [
            "REED_FORCE_UNTRUSTED_FOR_TEST": "1",
            "GITHUB_ACTIONS": "true",
            "RUNNER_ENVIRONMENT": "github-hosted",
        ]
        #expect(LaunchPresentation.isForcedUntrustedForTest(environment: hosted))
        #expect(
            !LaunchPresentation.isForcedUntrustedForTest(
                environment: ["REED_FORCE_UNTRUSTED_FOR_TEST": "1"]
            )
        )
        #expect(
            !LaunchPresentation.isForcedUntrustedForTest(
                environment: ["REED_FORCE_UNTRUSTED_FOR_TEST": "1", "GITHUB_ACTIONS": "true"]
            )
        )
        #expect(
            !LaunchPresentation.isForcedUntrustedForTest(
                environment: ["REED_FORCE_UNTRUSTED_FOR_TEST": "1", "RUNNER_ENVIRONMENT": "github-hosted"]
            )
        )
        #expect(
            !LaunchPresentation.isForcedUntrustedForTest(
                environment: ["GITHUB_ACTIONS": "true", "RUNNER_ENVIRONMENT": "github-hosted"]
            )
        )
        #expect(
            !LaunchPresentation.isForcedUntrustedForTest(
                environment: [
                    "REED_FORCE_UNTRUSTED_FOR_TEST": "0",
                    "GITHUB_ACTIONS": "true",
                    "RUNNER_ENVIRONMENT": "github-hosted",
                ]
            )
        )
        #expect(
            !LaunchPresentation.isForcedUntrustedForTest(
                environment: [
                    "REED_FORCE_UNTRUSTED_FOR_TEST": "1",
                    "GITHUB_ACTIONS": "true",
                    "RUNNER_ENVIRONMENT": "self-hosted",
                ]
            )
        )
    }

    @Test("Packaged verifier can override OpenRouter only on hosted CI with a loopback endpoint and key")
    func hostedTestOverrideGate() {
        let hosted: [String: String] = [
            "REED_TEST_OPENROUTER_OVERRIDE": "1",
            "GITHUB_ACTIONS": "true",
            "RUNNER_ENVIRONMENT": "github-hosted",
            "REED_TEST_OPENROUTER_ENDPOINT": "http://127.0.0.1:43210/api/v1/chat/completions",
            "REED_TEST_OPENROUTER_API_KEY": "fixture-key-not-real",
        ]
        #expect(LaunchPresentation.isHostedTestOverrideEnabled(environment: hosted))
        let overrides = LaunchPresentation.hostedTestOverrides(environment: hosted)
        #expect(overrides.openRouterEndpoint?.absoluteString == hosted["REED_TEST_OPENROUTER_ENDPOINT"])
        #expect(overrides.openRouterAPIKey == "fixture-key-not-real")

        for missing in ["GITHUB_ACTIONS", "RUNNER_ENVIRONMENT", "REED_TEST_OPENROUTER_OVERRIDE"] {
            var environment = hosted
            environment.removeValue(forKey: missing)
            #expect(!LaunchPresentation.isHostedTestOverrideEnabled(environment: environment))
            #expect(LaunchPresentation.hostedTestOverrides(environment: environment) == .none)
        }
        var notActions = hosted
        notActions["GITHUB_ACTIONS"] = "false"
        #expect(LaunchPresentation.hostedTestOverrides(environment: notActions) == .none)
        var selfHosted = hosted
        selfHosted["RUNNER_ENVIRONMENT"] = "self-hosted"
        #expect(LaunchPresentation.hostedTestOverrides(environment: selfHosted) == .none)
        var zeroOptIn = hosted
        zeroOptIn["REED_TEST_OPENROUTER_OVERRIDE"] = "0"
        #expect(LaunchPresentation.hostedTestOverrides(environment: zeroOptIn) == .none)

        for rejected in [
            "http://api.example.com/api/v1/chat/completions",
            "https://api.example.com/api/v1/chat/completions",
            "https://127.0.0.1:43210/api/v1/chat/completions",
            "http://127.0.0.1.example.com/api/v1/chat/completions",
            "http://localhost.example.com/api/v1/chat/completions",
            "ftp://127.0.0.1/api/v1/chat/completions",
            "",
            "not a url",
        ] {
            var environment = hosted
            environment["REED_TEST_OPENROUTER_ENDPOINT"] = rejected
            let parsed = LaunchPresentation.hostedTestOverrides(environment: environment)
            #expect(parsed.openRouterEndpoint == nil, "endpoint override should reject \(rejected)")
            #expect(parsed.openRouterAPIKey == "fixture-key-not-real")
        }
        for accepted in [
            "http://127.0.0.1:43210/api/v1/chat/completions",
            "http://localhost:43210/api/v1/chat/completions",
            "http://[::1]:43210/api/v1/chat/completions",
        ] {
            var environment = hosted
            environment["REED_TEST_OPENROUTER_ENDPOINT"] = accepted
            #expect(
                LaunchPresentation.hostedTestOverrides(environment: environment).openRouterEndpoint?.absoluteString
                    == accepted
            )
        }

        var blankKey = hosted
        blankKey["REED_TEST_OPENROUTER_API_KEY"] = "   "
        #expect(LaunchPresentation.hostedTestOverrides(environment: blankKey).openRouterAPIKey == nil)
        var noKey = hosted
        noKey.removeValue(forKey: "REED_TEST_OPENROUTER_API_KEY")
        #expect(LaunchPresentation.hostedTestOverrides(environment: noKey).openRouterAPIKey == nil)
        #expect(LaunchPresentation.hostedTestOverrides(environment: [:]) == .none)
    }
}
