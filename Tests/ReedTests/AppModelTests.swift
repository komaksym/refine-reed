import Foundation
import ReedCore
import Security
import Testing

@testable import ReedKit

private final class FakeLaunchAtLogin: LaunchAtLoginControlling {
    var isEnabled: Bool = false
    var statusDescription: String = "Off"
    var errorToThrow: Error?
    private(set) var setCalls: [Bool] = []

    func setEnabled(_ enabled: Bool) throws {
        setCalls.append(enabled)
        if let errorToThrow { throw errorToThrow }
        isEnabled = enabled
        statusDescription = enabled ? "On" : "Off"
    }
}

private enum FakeLoginError: Error, LocalizedError {
    case denied

    var errorDescription: String? { "Login item denied in test." }
}

@Suite("App model settings, privacy and coaching state")
@MainActor
struct AppModelTests {
    private struct Fixture {
        let model: AppModel
        let history: HistoryStore
        let configStore: InMemoryConfigStore
        let secretStore: InMemorySecretStore
        let launchAtLogin: FakeLaunchAtLogin
        let coordinator: SuggestionCoordinator
        let surface: FakeTextSurface
    }

    private func makeFixture(
        now: Date = makeDate(2026, 12, 23, 12),
        accessibility: Bool = true,
        keyPresent: Bool = false,
        hasSavedConfig: Bool = true,
        accessibilityProvider: (() -> Bool)? = nil,
        accessibilityPrompt: (() -> Void)? = nil,
        openAccessibilitySettingsAction: (() -> Bool)? = nil,
        nowProvider: (() -> Date)? = nil
    ) throws -> Fixture {
        let history = try HistoryStore(path: ":memory:")
        let configStore = InMemoryConfigStore(hasSavedConfig: hasSavedConfig)
        let secretStore = InMemorySecretStore(key: keyPresent ? "fixture-key-not-real" : nil)
        let surface = FakeTextSurface(snapshot: nil)
        let coordinator = SuggestionCoordinator(
            client: StubSuggestionClient { _, _, _ in nil },
            configProvider: { configStore.load() },
            apiKeyProvider: { try secretStore.readAPIKey() },
            surface: surface,
            history: history,
            now: nowProvider ?? { now }
        )
        let launch = FakeLaunchAtLogin()
        let model = AppModel(
            historyStore: history,
            configStore: configStore,
            secretStore: secretStore,
            coordinator: coordinator,
            launchAtLoginController: launch,
            calendar: fixedCalendar(),
            now: nowProvider ?? { now },
            accessibilityProvider: accessibilityProvider ?? { accessibility },
            accessibilityPrompt: accessibilityPrompt ?? {},
            openAccessibilitySettingsAction: openAccessibilitySettingsAction ?? { true }
        )
        return Fixture(
            model: model,
            history: history,
            configStore: configStore,
            secretStore: secretStore,
            launchAtLogin: launch,
            coordinator: coordinator,
            surface: surface
        )
    }

    @Test("Model ID, prompt override and exclusion list persist through the config store")
    func configPersistence() throws {
        let fixture = try makeFixture()
        let model = fixture.model
        #expect(model.config.modelID == "google/gemma-4-26b-a4b-it")

        model.updateModelID("  vendor/model-v2 ")
        #expect(fixture.configStore.config.modelID == "  vendor/model-v2 ")
        #expect(model.config.normalizedModelID == "vendor/model-v2")

        model.updatePromptOverride("Use concise Polish.")
        #expect(fixture.configStore.load().promptOverride == "Use concise Polish.")
        #expect(model.promptOverrideMessage == nil)
        model.resetPromptOverride()
        #expect(fixture.configStore.load().promptOverride.isEmpty)
        #expect(model.promptOverrideMessage == "Custom prompt cleared. Using the built-in prompt.")

        model.updateEnglishPromptOverride("Preserve UK spelling.")
        #expect(fixture.configStore.load().englishPromptOverride == "Preserve UK spelling.")
        #expect(model.englishPromptOverrideMessage == nil)
        model.resetEnglishPromptOverride()
        #expect(fixture.configStore.load().englishPromptOverride.isEmpty)
        #expect(model.englishPromptOverrideMessage == "Custom English prompt cleared. Using the built-in prompt.")

        #expect(model.config.languageMode == .auto)
        model.updateLanguageMode(.englishOnly)
        #expect(fixture.configStore.load().languageMode == .englishOnly)
        model.updateLanguageMode(.polishOnly)
        #expect(fixture.configStore.load().languageMode == .polishOnly)
        model.updateLanguageMode(.auto)
        #expect(fixture.configStore.load().languageMode == .auto)

        model.updateExcludedBundleIDs(text: "com.example.Editor\n\n com.other.App \ncom.example.Editor")
        #expect(fixture.configStore.load().excludedBundleIDs == ["com.example.Editor", "com.other.App"])
        #expect(model.exclusionMessage == nil)
        model.resetExcludedBundleIDs()
        #expect(fixture.configStore.load().excludedBundleIDs == ExclusionPolicy.defaultExcludedBundleIDs)
        #expect(model.exclusionMessage == "Default exclusions restored.")
        model.updateExcludedBundleIDs(text: "com.example.Only")
        #expect(model.exclusionMessage == nil)
    }

    @Test("API key is saved in the secret store boundary and never left in the draft")
    func apiKeyLifecycle() throws {
        let fixture = try makeFixture()
        let model = fixture.model
        #expect(!model.hasAPIKey)

        model.apiKeyDraft = "   "
        model.saveAPIKey()
        #expect(model.keyMessageIsError)
        #expect(!model.hasAPIKey)

        model.apiKeyDraft = "fixture-key-not-real"
        model.saveAPIKey()
        #expect(model.hasAPIKey)
        #expect(model.apiKeyDraft.isEmpty)
        #expect(model.keyMessage == "Saved in macOS Keychain.")
        #expect(!model.keyMessageIsError)
        #expect(try fixture.secretStore.readAPIKey() == "fixture-key-not-real")

        model.removeAPIKey()
        #expect(!model.hasAPIKey)
        #expect(try fixture.secretStore.readAPIKey() == nil)
        #expect(model.keyMessage == "Key removed from Keychain.")
    }

    @Test("Keychain read, write and delete errors surface distinctly from a missing key")
    func keychainErrorsSurface() throws {
        let fixture = try makeFixture()
        let model = fixture.model
        let readError = SecretStoreError.read(errSecInteractionNotAllowed)
        fixture.secretStore.readError = readError
        model.refreshAPIKeyStatus()
        #expect(!model.hasAPIKey)
        #expect(model.statusText == "Ready · Keychain error")
        #expect(model.keyMessageIsError)
        #expect(model.keyMessage == readError.message)
        #expect(readError.message != SecretStoreError.read(errSecAuthFailed).message)

        fixture.secretStore.readError = nil
        model.refreshAPIKeyStatus()
        #expect(model.keyMessage == nil)
        #expect(!model.keyMessageIsError)

        let writeError = SecretStoreError.write(errSecInteractionNotAllowed)
        fixture.secretStore.writeError = writeError
        model.apiKeyDraft = "fixture-key-not-real"
        model.saveAPIKey()
        #expect(!model.hasAPIKey)
        #expect(model.keyMessageIsError)
        #expect(model.keyMessage == writeError.message)
        #expect(model.apiKeyDraft.isEmpty)
        #expect(writeError.message != readError.message)

        fixture.secretStore.writeError = nil
        model.apiKeyDraft = "fixture-key-not-real"
        model.saveAPIKey()
        #expect(model.hasAPIKey)

        let deleteError = SecretStoreError.delete(errSecInteractionNotAllowed)
        fixture.secretStore.deleteError = deleteError
        model.removeAPIKey()
        #expect(model.hasAPIKey)
        #expect(model.keyMessageIsError)
        #expect(model.keyMessage == deleteError.message)
        #expect(deleteError.message != writeError.message)
    }

    @Test("Leaving Settings or clearing the draft removes any typed API key")
    func apiKeyDraftClearedOutsideSettings() throws {
        let fixture = try makeFixture()
        let model = fixture.model
        model.openSection(.settings)
        model.apiKeyDraft = "draft-key-not-real"
        model.openSection(.insights)
        #expect(model.apiKeyDraft.isEmpty)

        model.apiKeyDraft = "draft-key-not-real"
        model.clearAPIKeyDraft()
        #expect(model.apiKeyDraft.isEmpty)
    }

    @Test("Launch at login toggle uses the controller and reports failures")
    func launchAtLogin() throws {
        let fixture = try makeFixture()
        let model = fixture.model
        model.setLaunchAtLogin(true)
        #expect(fixture.launchAtLogin.isEnabled)
        #expect(model.launchAtLoginEnabled)
        #expect(fixture.configStore.load().launchAtLogin)
        #expect(model.launchAtLoginMessage == "On · On")
        #expect(!model.launchAtLoginMessageIsError)

        fixture.launchAtLogin.errorToThrow = FakeLoginError.denied
        model.setLaunchAtLogin(false)
        #expect(model.launchAtLoginEnabled)
        #expect(model.launchAtLoginMessageIsError)
        #expect(model.launchAtLoginMessage?.contains("Login item denied in test.") == true)
    }

    @Test("Insights expose search, ranges, stats and clearing local history")
    func insightsAndHistory() throws {
        let fixture = try makeFixture()
        let model = fixture.model
        let now = makeDate(2026, 12, 23, 12)
        try fixture.history.recordAccepted(
            original: "Wczoraj poszłem do sklepu.",
            suggestion: "Wczoraj poszedłem do sklepu.",
            explanation: "Przeszłość.",
            category: .inflection,
            edits: TextDiff.edits(original: "Wczoraj poszłem do sklepu.", suggestion: "Wczoraj poszedłem do sklepu."),
            appBundleID: "com.example.Writer",
            at: now.addingTimeInterval(-3600)
        )
        try fixture.history.recordAccepted(
            original: "Wczoraj poszłem do sklepu.",
            suggestion: "Wczoraj poszedłem do sklepu.",
            explanation: "Przeszłość.",
            category: .inflection,
            edits: TextDiff.edits(original: "Wczoraj poszłem do sklepu.", suggestion: "Wczoraj poszedłem do sklepu."),
            appBundleID: "com.example.Writer",
            at: now.addingTimeInterval(-7200)
        )
        try fixture.history.recordAccepted(
            original: "Lubie kawe",
            suggestion: "Lubię kawę",
            explanation: "Diakrytyki.",
            category: .spelling,
            edits: TextDiff.edits(original: "Lubie kawe", suggestion: "Lubię kawę"),
            appBundleID: "com.example.Writer",
            at: now.addingTimeInterval(-10800)
        )
        model.refreshInsights()
        #expect(model.stats.totalAccepted == 3)
        #expect(model.stats.recurringEdits.count == 1)
        #expect(model.corrections.count == 3)
        #expect(model.stats.buckets.count == 7)

        model.setSearchText("lubie")
        #expect(model.corrections.count == 1)
        #expect(model.corrections.first?.original == "Lubie kawe")
        #expect(model.stats.totalAccepted == 3)

        model.setSearchText("POSZLEM")
        #expect(model.corrections.count == 2)
        model.setSearchText("nie ma")
        #expect(model.corrections.isEmpty)

        model.setSearchText("")
        model.setInsightRange(.allTime)
        #expect(model.insightRange == .allTime)
        #expect(model.corrections.count == 3)
        #expect(model.periodLabel != "All recorded history")

        model.clearHistory()
        #expect(model.corrections.isEmpty)
        #expect(model.stats.totalAccepted == 0)
        #expect(model.historyMessage == "Local history and reports cleared.")
    }

    @Test("Insights and Coaching filter Polish and English rows independently")
    func languageFilters() throws {
        let fixture = try makeFixture()
        let model = fixture.model
        let now = makeDate(2026, 12, 23, 12)
        try fixture.history.recordAccepted(
            original: "Lubie kawe.",
            suggestion: "Lubię kawę.",
            explanation: "Added diacritics.",
            category: .spelling,
            edits: TextDiff.edits(original: "Lubie kawe.", suggestion: "Lubię kawę."),
            language: .polish,
            at: now.addingTimeInterval(-3600)
        )
        try fixture.history.recordAccepted(
            original: "She depend from me.",
            suggestion: "She depends on me.",
            explanation: "Fixed agreement and preposition.",
            category: .inflection,
            edits: TextDiff.edits(original: "She depend from me.", suggestion: "She depends on me."),
            language: .english,
            at: now.addingTimeInterval(-1800)
        )

        model.setInsightLanguageFilter(.all)
        #expect(model.corrections.count == 2)
        model.setInsightLanguageFilter(.polish)
        #expect(model.corrections.count == 1)
        #expect(model.corrections.first?.language == .polish)
        model.setInsightLanguageFilter(.english)
        #expect(model.corrections.count == 1)
        #expect(model.corrections.first?.language == .english)

        model.setCoachingLanguageFilter(.english)
        model.generateCoachingNow()
        #expect(model.reports.count == 1)
        #expect(model.selectedReport?.language == .english)
        #expect(model.selectedReport?.totalAccepted == 1)

        model.setCoachingLanguageFilter(.polish)
        #expect(model.reports.isEmpty)
        model.generateCoachingNow()
        #expect(model.reports.count == 1)
        #expect(model.selectedReport?.language == .polish)

        model.setCoachingLanguageFilter(.all)
        #expect(model.reports.count == 2)
    }

    @Test("On-demand and scheduled coaching reports update selection and archive")
    func coachingState() throws {
        let fixture = try makeFixture()
        let model = fixture.model
        #expect(model.reports.isEmpty)
        #expect(model.selectedReport == nil)
        #expect(model.nextReportLabel.contains("Sunday"))
        #expect(model.nextReportLabel.contains("19:00"))

        model.generateCoachingNow()
        #expect(model.reports.count == 1)
        #expect(model.selectedReport?.trigger == .onDemand)
        #expect(model.section == .coaching)
        #expect(model.coachingMessage == "Report generated from your last 7 days.")
        #expect(!model.coachingMessageIsError)

        #expect(model.scheduledCoachingTick())
        #expect(model.reports.count == 2)
        #expect(model.selectedReport?.trigger == .scheduled)
        #expect(model.coachingMessage == "Your Sunday coaching report is ready.")
        #expect(!model.scheduledCoachingTick())

        let olderID = model.reports.last?.id
        model.selectReport(id: olderID)
        #expect(model.selectedReport?.id == olderID)
    }

    @Test("Status text reflects accessibility, key and watcher phases")
    func statusText() throws {
        let fixture = try makeFixture(accessibility: false, keyPresent: false)
        let model = fixture.model
        #expect(!model.accessibilityTrusted)
        #expect(model.statusText == "Accessibility needed")
        #expect(model.needsAttention)

        model.refreshAccessibilityStatus()
        #expect(!model.accessibilityTrusted)
        // The provider stays false in this fixture; simulate a grant via a new fixture below.

        let granted = try makeFixture(accessibility: true, keyPresent: true)
        granted.model.setWatcherPhase(.idle)
        #expect(granted.model.statusText == "Ready · ⌃⇧Space")
        #expect(!granted.model.needsAttention)
        granted.model.setWatcherPhase(.checking)
        #expect(granted.model.statusText == "Checking…")
        granted.model.setWatcherPhase(.clean)
        #expect(granted.model.statusText == "Looks good")
        granted.model.setWatcherPhase(.notice(.tooShort))
        #expect(granted.model.statusText == "Too short to check")
        let suggestion = Suggestion(
            original: "Lubie kawe.",
            suggested: "Lubię kawę.",
            explanation: "Added diacritics.",
            category: .spelling,
            edits: TextDiff.edits(original: "Lubie kawe.", suggestion: "Lubię kawę."),
            selection: NSRange(location: 11, length: 0),
            revision: 1
        )
        granted.model.setWatcherPhase(.suggesting(suggestion))
        #expect(granted.model.statusText == "Suggestion ready · Tab")
        granted.model.setWatcherPhase(.error(.rateLimited(retryAfter: 3)))
        #expect(granted.model.statusText == "Check failed")
        #expect(granted.model.needsAttention)
        granted.model.setWatcherPhase(.error(.missingAPIKey))
        #expect(granted.model.statusText == "Ready · Key needed")
    }

    @Test("A granted accessibility provider updates the model")
    func accessibilityGrant() throws {
        let history = try HistoryStore(path: ":memory:")
        let configStore = InMemoryConfigStore()
        let secretStore = InMemorySecretStore(key: "fixture-key-not-real")
        let surface = FakeTextSurface(snapshot: nil)
        let coordinator = SuggestionCoordinator(
            client: StubSuggestionClient { _, _, _ in nil },
            configProvider: { configStore.load() },
            apiKeyProvider: { try secretStore.readAPIKey() },
            surface: surface,
            history: history,
            now: { makeDate(2026, 12, 23, 12) }
        )
        var trusted = false
        let model = AppModel(
            historyStore: history,
            configStore: configStore,
            secretStore: secretStore,
            coordinator: coordinator,
            launchAtLoginController: FakeLaunchAtLogin(),
            calendar: fixedCalendar(),
            now: { makeDate(2026, 12, 23, 12) },
            accessibilityProvider: { trusted }
        )
        #expect(!model.accessibilityTrusted)
        trusted = true
        model.refreshAccessibilityStatus()
        #expect(model.accessibilityTrusted)
        #expect(model.statusText == "Ready · ⌃⇧Space")
    }

    @Test("Accessibility refresh follows the live trust check and never fakes a grant")
    func accessibilityRefreshRespectsLiveTrust() throws {
        let history = try HistoryStore(path: ":memory:")
        let configStore = InMemoryConfigStore()
        let secretStore = InMemorySecretStore(key: "fixture-key-not-real")
        let surface = FakeTextSurface(snapshot: nil)
        let coordinator = SuggestionCoordinator(
            client: StubSuggestionClient { _, _, _ in nil },
            configProvider: { configStore.load() },
            apiKeyProvider: { try secretStore.readAPIKey() },
            surface: surface,
            history: history,
            now: { makeDate(2026, 12, 23, 12) }
        )
        var trusted = false
        var promptCalls = 0
        let model = AppModel(
            historyStore: history,
            configStore: configStore,
            secretStore: secretStore,
            coordinator: coordinator,
            launchAtLoginController: FakeLaunchAtLogin(),
            calendar: fixedCalendar(),
            now: { makeDate(2026, 12, 23, 12) },
            accessibilityProvider: { trusted },
            accessibilityPrompt: { promptCalls += 1 }
        )

        #expect(!model.accessibilityTrusted)
        #expect(model.accessibilityPermission == AccessibilityPermissionState(isTrusted: false))
        #expect(model.accessibilityPermission.showsRequestAction)
        #expect(model.accessibilityPermission.showsSystemSettingsAction)
        #expect(model.accessibilityPermission.recoveryHint?.contains("Quit and reopen Refine Reed") == true)
        #expect(model.accessibilityPermission.recoveryHint?.contains("−") == true)
        #expect(
            model.accessibilityPermission.recoveryHint?.contains(
                "tccutil reset Accessibility com.refinereed.app"
            ) == true
        )

        model.requestAccessibilityPermission()
        #expect(promptCalls == 1)
        #expect(!model.accessibilityTrusted)
        #expect(model.statusText == "Accessibility needed")

        trusted = true
        #expect(!model.accessibilityTrusted)
        #expect(model.accessibilityPermission.showsRequestAction)

        model.refreshAccessibilityStatus()
        #expect(promptCalls == 1)
        #expect(model.accessibilityTrusted)
        #expect(model.statusText == "Ready · ⌃⇧Space")
        #expect(model.accessibilityPermission == AccessibilityPermissionState(isTrusted: true))
        #expect(!model.accessibilityPermission.showsRequestAction)
        #expect(!model.accessibilityPermission.showsSystemSettingsAction)
        #expect(model.accessibilityPermission.recoveryHint == nil)

        trusted = false
        model.refreshAccessibilityStatus()
        #expect(!model.accessibilityTrusted)
        #expect(model.accessibilityPermission.showsRequestAction)
        #expect(model.accessibilityPermission.showsSystemSettingsAction)
        #expect(model.accessibilityPermission.recoveryHint != nil)
    }

    @Test("Insights expose checked, word and dismissal counters with aligned buckets")
    func activityStats() throws {
        let fixture = try makeFixture()
        let model = fixture.model
        try fixture.history.recordActivity(.sentencesChecked, count: 2, at: makeDate(2026, 12, 22, 10))
        try fixture.history.recordActivity(.wordsChecked, count: 14, at: makeDate(2026, 12, 22, 10))
        try fixture.history.recordActivity(.suggestionsDismissed, count: 1, at: makeDate(2026, 12, 22, 11))
        try fixture.history.recordActivity(.sentencesChecked, count: 1, at: makeDate(2026, 12, 16, 11))
        model.refreshInsights()
        #expect(model.stats.sentencesChecked == 2)
        #expect(model.stats.wordsChecked == 14)
        #expect(model.stats.suggestionsDismissed == 1)
        #expect(model.stats.buckets.count == 7)
        #expect(model.stats.checkedBuckets.count == 7)
        #expect(model.stats.checkedBuckets.map(\.count).reduce(0, +) == 2)

        model.setInsightRange(.allTime)
        #expect(model.stats.sentencesChecked == 3)
        #expect(model.stats.checkedBuckets.count == 12)

        model.setInsightRange(.last7Days)
        #expect(model.stats.sentencesChecked == 2)
    }

    @Test("Seven and 30 day labels match inclusive calendar windows")
    func calendarWindowLabels() throws {
        let fixture = try makeFixture()
        let model = fixture.model
        #expect(model.insightRange == .last7Days)
        #expect(model.periodLabel.contains("Dec 17"))
        #expect(model.periodLabel.contains("23, 2026"))
        #expect(!model.periodLabel.contains("Dec 16"))

        model.setInsightRange(.last30Days)
        #expect(model.periodLabel.contains("Nov 24"))
        #expect(model.periodLabel.contains("Dec 23"))

        model.setInsightRange(.allTime)
        #expect(model.periodLabel == "All recorded history")

        model.setInsightRange(.last7Days)
        model.generateCoachingNow()
        #expect(model.selectedReport?.periodStart == makeDate(2026, 12, 17, 0, 0))
        #expect(model.selectedReportPeriodLabel.contains("Dec 17"))
        #expect(model.selectedReportPeriodLabel.contains("23, 2026"))
        #expect(!model.selectedReportPeriodLabel.contains("Dec 16"))
    }

    @Test("Menu-bar status refresh callback fires after saving and removing the API key")
    func apiKeyRefreshCallback() throws {
        let fixture = try makeFixture()
        let model = fixture.model
        var refreshes = 0
        model.onStatusRefresh = { refreshes += 1 }

        model.apiKeyDraft = "   "
        model.saveAPIKey()
        #expect(refreshes == 0)

        model.apiKeyDraft = "fixture-key-not-real"
        model.saveAPIKey()
        #expect(refreshes == 1)
        #expect(model.hasAPIKey)

        model.removeAPIKey()
        #expect(refreshes == 2)
        #expect(!model.hasAPIKey)

        fixture.secretStore.writeError = SecretStoreError.write(errSecInteractionNotAllowed)
        model.apiKeyDraft = "fixture-key-not-real"
        model.saveAPIKey()
        #expect(refreshes == 3)
        #expect(!model.hasAPIKey)

        fixture.secretStore.writeError = nil
        model.apiKeyDraft = "fixture-key-not-real"
        model.saveAPIKey()
        #expect(refreshes == 4)
        #expect(model.hasAPIKey)

        fixture.secretStore.deleteError = SecretStoreError.delete(errSecInteractionNotAllowed)
        model.removeAPIKey()
        #expect(refreshes == 5)
        #expect(model.hasAPIKey)

        fixture.secretStore.deleteError = nil
        model.removeAPIKey()
        #expect(refreshes == 6)
        #expect(!model.hasAPIKey)
    }

    @Test("First-run launch-at-login default respects a subsequent user opt-out")
    func firstRunLaunchAtLoginRespectsOptOut() throws {
        let fixture = try makeFixture(hasSavedConfig: false)
        let enroller = LaunchAtLoginFirstRunEnroller(
            configStore: fixture.configStore,
            controller: fixture.launchAtLogin
        )
        #expect(enroller.applyIfNeeded(isPackagedApp: true, isProbe: false))
        #expect(fixture.launchAtLogin.isEnabled)
        #expect(fixture.configStore.load().launchAtLogin)

        fixture.model.refreshAll()
        #expect(fixture.model.launchAtLoginEnabled)
        fixture.model.setLaunchAtLogin(false)
        #expect(!fixture.launchAtLogin.isEnabled)
        #expect(!fixture.configStore.load().launchAtLogin)

        #expect(!enroller.applyIfNeeded(isPackagedApp: true, isProbe: false))
        #expect(!fixture.launchAtLogin.isEnabled)
        #expect(!fixture.configStore.load().launchAtLogin)
    }

    @Test("Re-check reports timestamped untrusted feedback and updates when trust changes")
    func accessibilityRecheckFeedback() throws {
        var trusted = false
        var clock = makeDate(2026, 12, 23, 12)
        let fixture = try makeFixture(
            accessibilityProvider: { trusted },
            nowProvider: { clock }
        )
        let model = fixture.model
        #expect(model.accessibilityCheckFeedback == nil)

        model.recheckAccessibilityStatus()
        #expect(!model.accessibilityTrusted)
        #expect(
            model.accessibilityCheckFeedback
                == "Still not granted by macOS (checked 12:00:00). "
                + "Quit and reopen Refine Reed, or run: tccutil reset Accessibility com.refinereed.app"
        )

        clock = clock.addingTimeInterval(7)
        model.recheckAccessibilityStatus()
        #expect(model.accessibilityCheckFeedback?.contains("Still not granted by macOS (checked 12:00:07)") == true)

        trusted = true
        model.refreshAccessibilityStatus()
        #expect(model.accessibilityTrusted)
        #expect(model.accessibilityCheckFeedback == "Accessibility granted.")

        model.recheckAccessibilityStatus()
        #expect(model.accessibilityTrusted)
        #expect(model.accessibilityCheckFeedback == "Accessibility granted.")

        trusted = false
        model.recheckAccessibilityStatus()
        #expect(!model.accessibilityTrusted)
        #expect(model.accessibilityCheckFeedback?.contains("Still not granted by macOS (checked 12:00:07)") == true)

        trusted = true
        model.recheckAccessibilityStatus()
        #expect(model.accessibilityTrusted)
        #expect(model.accessibilityCheckFeedback == "Accessibility granted.")

        trusted = false
        model.refreshAccessibilityStatus()
        #expect(!model.accessibilityTrusted)
        #expect(model.accessibilityCheckFeedback == nil)
    }

    @Test("Request access opens System Settings with feedback when the prompt is suppressed")
    func requestAccessOpensSettingsWhenUntrusted() throws {
        var promptCalls = 0
        var openCalls = 0
        let fixture = try makeFixture(
            accessibility: false,
            accessibilityPrompt: { promptCalls += 1 },
            openAccessibilitySettingsAction: {
                openCalls += 1
                return true
            }
        )
        let model = fixture.model
        let openedFeedback =
            "Opened Accessibility settings. Enable Refine Reed there (macOS may hide repeat prompts)."

        model.requestAccessibilityPermission(openSettingsIfUntrusted: true)
        #expect(promptCalls == 1)
        #expect(openCalls == 1)
        #expect(!model.accessibilityTrusted)
        #expect(model.accessibilityCheckFeedback == openedFeedback)

        model.accessibilityCheckFeedback = nil
        model.openAccessibilitySettings()
        #expect(openCalls == 2)
        #expect(model.accessibilityCheckFeedback == openedFeedback)
    }

    @Test("Request access skips System Settings when Accessibility is already trusted")
    func requestAccessSkipsSettingsWhenTrusted() throws {
        var trusted = false
        var promptCalls = 0
        var openCalls = 0
        let fixture = try makeFixture(
            accessibilityProvider: { trusted },
            accessibilityPrompt: { promptCalls += 1 },
            openAccessibilitySettingsAction: {
                openCalls += 1
                return true
            }
        )
        let model = fixture.model
        model.recheckAccessibilityStatus()
        #expect(model.accessibilityCheckFeedback?.contains("Still not granted") == true)

        trusted = true
        model.requestAccessibilityPermission(openSettingsIfUntrusted: true)
        #expect(promptCalls == 1)
        #expect(openCalls == 0)
        #expect(model.accessibilityTrusted)
        #expect(model.accessibilityCheckFeedback == "Accessibility granted.")
    }

    @Test("Launch request prompts without opening System Settings")
    func requestAccessDefaultDoesNotOpenSettings() throws {
        var promptCalls = 0
        var openCalls = 0
        let fixture = try makeFixture(
            accessibility: false,
            accessibilityPrompt: { promptCalls += 1 },
            openAccessibilitySettingsAction: {
                openCalls += 1
                return true
            }
        )
        let model = fixture.model
        model.requestAccessibilityPermission()
        #expect(promptCalls == 1)
        #expect(openCalls == 0)
        #expect(!model.accessibilityTrusted)
        #expect(model.accessibilityCheckFeedback == nil)
    }

    @Test("System Settings open failure shows manual fallback instructions")
    func accessibilitySettingsOpenFailureShowsFallback() throws {
        var openCalls = 0
        let fixture = try makeFixture(
            accessibility: false,
            openAccessibilitySettingsAction: {
                openCalls += 1
                return false
            }
        )
        let model = fixture.model
        let fallback =
            "Could not open System Settings. Open Privacy & Security → Accessibility and enable Refine Reed."

        model.requestAccessibilityPermission(openSettingsIfUntrusted: true)
        #expect(openCalls == 1)
        #expect(model.accessibilityCheckFeedback == fallback)

        model.accessibilityCheckFeedback = nil
        model.openAccessibilitySettings()
        #expect(openCalls == 2)
        #expect(model.accessibilityCheckFeedback == fallback)
    }

    @Test("Titlebar navigation history supports back, forward and fresh section visits")
    func navigationHistory() throws {
        let fixture = try makeFixture()
        let model = fixture.model
        #expect(model.section == .insights)
        #expect(!model.canGoBack)
        #expect(!model.canGoForward)
        #expect(!model.goBack())
        #expect(!model.goForward())

        model.openSection(.coaching)
        #expect(model.backStack == [.insights])
        #expect(model.forwardStack.isEmpty)
        #expect(model.canGoBack)
        #expect(!model.canGoForward)

        model.openSection(.coaching)
        #expect(model.backStack == [.insights])

        model.openSection(.settings)
        #expect(model.backStack == [.insights, .coaching])
        #expect(model.section == .settings)
        model.apiKeyDraft = "draft-key-not-real"

        #expect(model.goBack())
        #expect(model.section == .coaching)
        #expect(model.apiKeyDraft.isEmpty)
        #expect(model.backStack == [.insights])
        #expect(model.forwardStack == [.settings])

        #expect(model.goBack())
        #expect(model.section == .insights)
        #expect(model.backStack.isEmpty)
        #expect(model.forwardStack == [.settings, .coaching])
        #expect(!model.canGoBack)
        #expect(!model.goBack())

        #expect(model.goForward())
        #expect(model.section == .coaching)
        #expect(model.backStack == [.insights])
        #expect(model.forwardStack == [.settings])

        model.openSection(.settings)
        #expect(model.backStack == [.insights, .coaching])
        #expect(model.forwardStack.isEmpty)
        #expect(!model.canGoForward)

        model.resetNavigation(to: .insights)
        #expect(model.section == .insights)
        #expect(model.backStack.isEmpty)
        #expect(model.forwardStack.isEmpty)
    }

    @Test("Prompt override reset clears custom text and shows confirmation feedback")
    func resetPromptOverrideFeedback() throws {
        let fixture = try makeFixture()
        let model = fixture.model
        #expect(model.config.promptOverride.isEmpty)
        #expect(model.promptOverrideMessage == nil)

        model.updatePromptOverride("Use concise Polish.")
        #expect(model.config.promptOverride == "Use concise Polish.")
        #expect(model.promptOverrideMessage == nil)

        model.resetPromptOverride()
        #expect(model.config.promptOverride.isEmpty)
        #expect(fixture.configStore.load().promptOverride.isEmpty)
        #expect(model.promptOverrideMessage == "Custom prompt cleared. Using the built-in prompt.")

        model.updatePromptOverride("Prefer short sentences.")
        #expect(model.promptOverrideMessage == nil)
        #expect(fixture.configStore.load().promptOverride == "Prefer short sentences.")
    }
}
