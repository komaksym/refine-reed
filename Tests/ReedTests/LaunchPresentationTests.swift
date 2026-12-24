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
}
