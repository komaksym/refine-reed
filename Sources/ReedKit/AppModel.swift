import AppKit
import ApplicationServices
import Combine
import Foundation
import ReedCore

public enum AppSection: String, CaseIterable, Identifiable, Sendable {
    case insights
    case coaching
    case settings

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .insights: return "Insights"
        case .coaching: return "Coaching"
        case .settings: return "Settings"
        }
    }

    public var symbolName: String {
        switch self {
        case .insights: return "chart.bar.xaxis"
        case .coaching: return "text.book.closed"
        case .settings: return "slider.horizontal.3"
        }
    }
}

@MainActor
public final class AppModel: ObservableObject {
    public let historyStore: HistoryStore
    public let coachingService: CoachingService
    public let configStore: ConfigStore
    public let secretStore: SecretStore
    public let coordinator: SuggestionCoordinator

    /// Called after the API key state is saved or removed so the menu bar can refresh immediately.
    public var onStatusRefresh: (() -> Void)?

    private let launchAtLoginController: LaunchAtLoginControlling
    private let calendar: Calendar
    private let nowProvider: () -> Date
    private let accessibilityProvider: () -> Bool
    private let accessibilityPrompt: () -> Void
    private let openAccessibilitySettingsAction: () -> Bool
    private var apiKeyReadFailed = false

    @Published public var config: AppConfig
    @Published public var section: AppSection = .insights
    @Published public var insightRange: InsightRange = .last7Days
    @Published public var insightLanguageFilter: LanguageFilter = .all
    @Published public var coachingLanguageFilter: LanguageFilter = .all
    @Published public var searchText: String = ""
    @Published public var corrections: [AcceptedCorrection] = []
    @Published public var stats: InsightStats = InsightStats(
        totalAccepted: 0,
        sentencesChecked: 0,
        wordsChecked: 0,
        suggestionsDismissed: 0,
        categoryCounts: [],
        recurringEdits: [],
        buckets: [],
        checkedBuckets: []
    )
    @Published public var insightsError: String?
    @Published public var reports: [WeeklyCoachingReport] = []
    @Published public var selectedReportID: Int64?
    @Published public var coachingMessage: String?
    @Published public var coachingMessageIsError: Bool = false
    @Published public var hasAPIKey: Bool = false
    @Published public var apiKeyDraft: String = ""
    @Published public var keyMessage: String?
    @Published public var keyMessageIsError: Bool = false
    @Published public var launchAtLoginEnabled: Bool = false
    @Published public var launchAtLoginMessage: String?
    @Published public var launchAtLoginMessageIsError: Bool = false
    @Published public var accessibilityTrusted: Bool = false
    @Published public var accessibilityCheckFeedback: String?
    @Published public var watcherPhase: WatcherPhase = .idle
    @Published public var now: Date
    @Published public var historyMessage: String?
    @Published public var promptOverrideMessage: String?
    @Published public var englishPromptOverrideMessage: String?
    @Published public var exclusionMessage: String?
    @Published public private(set) var backStack: [AppSection] = []
    @Published public private(set) var forwardStack: [AppSection] = []

    public init(
        historyStore: HistoryStore,
        configStore: ConfigStore,
        secretStore: SecretStore,
        coordinator: SuggestionCoordinator,
        launchAtLoginController: LaunchAtLoginControlling = SystemLaunchAtLoginController(),
        calendar: Calendar = .current,
        now: @escaping () -> Date = Date.init,
        accessibilityProvider: @escaping () -> Bool = { AXIsProcessTrusted() },
        accessibilityPrompt: @escaping () -> Void = {
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
        },
        openAccessibilitySettingsAction: @escaping () -> Bool = {
            guard
                let url = URL(
                    string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
                )
            else { return false }
            return NSWorkspace.shared.open(url)
        }
    ) {
        self.historyStore = historyStore
        self.configStore = configStore
        self.secretStore = secretStore
        self.coordinator = coordinator
        self.launchAtLoginController = launchAtLoginController
        self.calendar = calendar
        self.nowProvider = now
        self.accessibilityProvider = accessibilityProvider
        self.accessibilityPrompt = accessibilityPrompt
        self.openAccessibilitySettingsAction = openAccessibilitySettingsAction
        self.config = configStore.load()
        self.now = now()
        self.coachingService = CoachingService(store: historyStore)
        self.hasAPIKey = false
        self.launchAtLoginEnabled = launchAtLoginController.isEnabled
        self.accessibilityTrusted = accessibilityProvider()
        self.watcherPhase = coordinator.phase
        refreshAll()
    }

    public var calendarForDisplay: Calendar { calendar }

    public var accessibilityPermission: AccessibilityPermissionState {
        AccessibilityPermissionState(isTrusted: accessibilityTrusted)
    }

    public var selectedReport: WeeklyCoachingReport? {
        if let id = selectedReportID, let match = reports.first(where: { $0.id == id }) {
            return match
        }
        return reports.first
    }

    public var nextReportDate: Date {
        coachingService.nextScheduledDate(after: now, calendar: calendar)
    }

    public var statusText: String {
        if !accessibilityTrusted { return "Accessibility needed" }
        if apiKeyReadFailed { return "Ready · Keychain error" }
        switch watcherPhase {
        case .idle:
            return hasAPIKey ? "Ready · ⌃⇧Space" : "Ready · Key needed"
        case .notice(let reason):
            return reason.noticeMessage
        case .checking:
            return "Checking…"
        case .suggesting:
            return "Suggestion ready · Tab"
        case .clean:
            return "Looks good"
        case .error(let error):
            if case .missingAPIKey = error { return "Ready · Key needed" }
            return "Check failed"
        }
    }

    public var needsAttention: Bool {
        if !accessibilityTrusted || !hasAPIKey { return true }
        if case .error = watcherPhase { return true }
        return false
    }

    public var periodLabel: String {
        let formatter = DateIntervalFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.timeZone = calendar.timeZone
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        switch insightRange {
        case .last7Days, .last30Days:
            let end = calendar.startOfDay(for: now)
            let start = insightRange.windowStart(now: now, calendar: calendar) ?? end
            return formatter.string(from: start, to: end)
        case .allTime:
            if let latest = corrections.first?.timestamp, let earliest = corrections.last?.timestamp {
                return formatter.string(from: earliest, to: latest)
            }
            return "All recorded history"
        }
    }

    public var selectedReportPeriodLabel: String {
        guard let report = selectedReport else { return "" }
        let formatter = DateIntervalFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.timeZone = calendar.timeZone
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: report.periodStart, to: report.periodEnd)
    }

    public var nextReportLabel: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "EEEE, MMM d 'at' HH:mm"
        return formatter.string(from: nextReportDate)
    }

    public func setWatcherPhase(_ phase: WatcherPhase) {
        watcherPhase = phase
    }

    public var canGoBack: Bool { !backStack.isEmpty }

    public var canGoForward: Bool { !forwardStack.isEmpty }

    public func openSection(_ section: AppSection) {
        navigate(to: section, recordingHistory: true)
    }

    @discardableResult
    public func goBack() -> Bool {
        guard let previous = backStack.popLast() else { return false }
        forwardStack.append(section)
        applySection(previous)
        return true
    }

    @discardableResult
    public func goForward() -> Bool {
        guard let next = forwardStack.popLast() else { return false }
        backStack.append(section)
        applySection(next)
        return true
    }

    func resetNavigation(to section: AppSection) {
        backStack.removeAll()
        forwardStack.removeAll()
        applySection(section)
    }

    private func navigate(to newSection: AppSection, recordingHistory: Bool) {
        guard newSection != section else {
            refreshCurrentSection()
            return
        }
        if recordingHistory {
            backStack.append(section)
            if backStack.count > 50 {
                backStack.removeFirst(backStack.count - 50)
            }
            forwardStack.removeAll()
        }
        applySection(newSection)
    }

    private func applySection(_ newSection: AppSection) {
        if section == .settings && newSection != .settings {
            apiKeyDraft = ""
        }
        section = newSection
        refreshCurrentSection()
    }

    public func clearAPIKeyDraft() {
        apiKeyDraft = ""
    }

    public func refreshCurrentSection() {
        switch section {
        case .insights:
            refreshInsights()
        case .coaching:
            refreshCoaching()
        case .settings:
            refreshAPIKeyStatus()
            refreshAccessibilityStatus()
            launchAtLoginEnabled = launchAtLoginController.isEnabled
        }
    }

    public func refreshAll() {
        refreshInsights()
        refreshCoaching()
        refreshAPIKeyStatus()
        refreshAccessibilityStatus()
        launchAtLoginEnabled = launchAtLoginController.isEnabled
    }

    public func refreshInsights() {
        now = nowProvider()
        let language = insightLanguageFilter.language
        do {
            corrections = try historyStore.fetchCorrections(
                search: searchText,
                range: insightRange,
                language: language,
                now: now,
                calendar: calendar
            )
            stats = try historyStore.stats(
                range: insightRange,
                language: language,
                now: now,
                calendar: calendar
            )
            insightsError = nil
        } catch {
            insightsError = (error as? HistoryStoreError)?.message ?? error.localizedDescription
        }
    }

    public func refreshCoaching() {
        now = nowProvider()
        do {
            reports = try coachingService.reports(
                limit: 50,
                language: coachingLanguageFilter.language
            )
            if let selectedReportID, reports.contains(where: { $0.id == selectedReportID }) {
                // Keep selection.
            } else {
                selectedReportID = reports.first?.id
            }
        } catch {
            coachingMessage = (error as? HistoryStoreError)?.message ?? error.localizedDescription
            coachingMessageIsError = true
        }
    }

    public func setInsightRange(_ range: InsightRange) {
        insightRange = range
        refreshInsights()
    }

    public func setInsightLanguageFilter(_ filter: LanguageFilter) {
        insightLanguageFilter = filter
        refreshInsights()
    }

    public func setCoachingLanguageFilter(_ filter: LanguageFilter) {
        coachingLanguageFilter = filter
        refreshCoaching()
    }

    public func setSearchText(_ text: String) {
        searchText = text
        refreshInsights()
    }

    public func selectReport(id: Int64?) {
        selectedReportID = id
    }

    public func generateCoachingNow() {
        do {
            let report = try coachingService.generateNow(
                language: coachingLanguageFilter,
                now: nowProvider(),
                calendar: calendar
            )
            refreshCoaching()
            selectedReportID = report.id
            coachingMessage = "Report generated from your last 7 days."
            coachingMessageIsError = false
            section = .coaching
        } catch {
            coachingMessage = (error as? HistoryStoreError)?.message ?? error.localizedDescription
            coachingMessageIsError = true
        }
    }

    @discardableResult
    public func scheduledCoachingTick() -> Bool {
        do {
            guard
                let report = try coachingService.generateScheduledIfDue(
                    now: nowProvider(),
                    calendar: calendar
                )
            else { return false }
            refreshCoaching()
            selectedReportID = report.id
            coachingMessage = "Your Sunday coaching report is ready."
            coachingMessageIsError = false
            return true
        } catch {
            coachingMessage = (error as? HistoryStoreError)?.message ?? error.localizedDescription
            coachingMessageIsError = true
            return false
        }
    }

    public func updateLanguageMode(_ mode: ProofreadingLanguageMode) {
        config.languageMode = mode
        persistConfig()
    }

    public func updateModelID(_ value: String) {
        config.modelID = value
        persistConfig()
    }

    public func updatePromptOverride(_ value: String) {
        config.promptOverride = value
        promptOverrideMessage = nil
        persistConfig()
    }

    public func resetPromptOverride() {
        config.promptOverride = ""
        persistConfig()
        promptOverrideMessage = "Custom prompt cleared. Using the built-in prompt."
    }

    public func updateEnglishPromptOverride(_ value: String) {
        config.englishPromptOverride = value
        englishPromptOverrideMessage = nil
        persistConfig()
    }

    public func resetEnglishPromptOverride() {
        config.englishPromptOverride = ""
        persistConfig()
        englishPromptOverrideMessage = "Custom English prompt cleared. Using the built-in prompt."
    }

    public func updateExcludedBundleIDs(text: String) {
        var seen = Set<String>()
        let items =
            text
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
        exclusionMessage = nil
        config.excludedBundleIDs = items
        persistConfig()
    }

    public func resetExcludedBundleIDs() {
        config.excludedBundleIDs = ExclusionPolicy.defaultExcludedBundleIDs
        persistConfig()
        exclusionMessage = "Default exclusions restored."
    }

    public func excludedBundleIDsText() -> String {
        config.excludedBundleIDs.joined(separator: "\n")
    }

    private func persistConfig() {
        configStore.save(config)
    }

    public func refreshAPIKeyStatus() {
        do {
            let newValue = try secretStore.readAPIKey() != nil
            if apiKeyReadFailed {
                apiKeyReadFailed = false
                keyMessage = nil
                keyMessageIsError = false
            }
            if newValue != hasAPIKey { hasAPIKey = newValue }
        } catch {
            apiKeyReadFailed = true
            hasAPIKey = false
            keyMessage = secretStoreMessage(error, fallback: "Could not read the API key from Keychain.")
            keyMessageIsError = true
        }
    }

    private func secretStoreMessage(_ error: Error, fallback: String) -> String {
        if let secretError = error as? SecretStoreError {
            return secretError.message
        }
        return fallback
    }

    public func saveAPIKey() {
        let trimmed = apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        defer { apiKeyDraft = "" }
        guard !trimmed.isEmpty else {
            keyMessage = "Enter an OpenRouter API key first."
            keyMessageIsError = true
            return
        }
        do {
            try secretStore.writeAPIKey(trimmed)
            apiKeyReadFailed = false
            hasAPIKey = true
            keyMessage = "Saved in macOS Keychain."
            keyMessageIsError = false
        } catch {
            do {
                hasAPIKey = try secretStore.readAPIKey() != nil
            } catch {
                hasAPIKey = false
            }
            keyMessage = secretStoreMessage(error, fallback: "Could not save the key to Keychain.")
            keyMessageIsError = true
        }
        onStatusRefresh?()
    }

    public func removeAPIKey() {
        do {
            try secretStore.deleteAPIKey()
            apiKeyReadFailed = false
            hasAPIKey = false
            apiKeyDraft = ""
            keyMessage = "Key removed from Keychain."
            keyMessageIsError = false
        } catch {
            keyMessage = secretStoreMessage(error, fallback: "Could not remove the key from Keychain.")
            keyMessageIsError = true
        }
        onStatusRefresh?()
    }

    public func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try launchAtLoginController.setEnabled(enabled)
            launchAtLoginEnabled = launchAtLoginController.isEnabled
            config.launchAtLogin = launchAtLoginEnabled
            persistConfig()
            launchAtLoginMessage = launchAtLoginEnabled ? "On · \(launchAtLoginController.statusDescription)" : "Off"
            launchAtLoginMessageIsError = false
        } catch {
            launchAtLoginEnabled = launchAtLoginController.isEnabled
            launchAtLoginMessage = "Packaged app required: \(error.localizedDescription)"
            launchAtLoginMessageIsError = true
        }
    }

    public func refreshAccessibilityStatus() {
        applyAccessibilityStatus(accessibilityProvider())
    }

    public func recheckAccessibilityStatus() {
        let trusted = accessibilityProvider()
        applyAccessibilityStatus(trusted)
        if trusted {
            accessibilityCheckFeedback = "Accessibility granted."
        } else {
            let checkedAt = accessibilityCheckTimeLabel()
            accessibilityCheckFeedback =
                "Still not granted by macOS (checked \(checkedAt)). Quit and reopen Refine Reed, "
                + "or run: tccutil reset Accessibility com.refinereed.app"
        }
    }

    func applyAccessibilityStatus(_ newValue: Bool) {
        let wasTrusted = accessibilityTrusted
        if newValue != accessibilityTrusted { accessibilityTrusted = newValue }
        if newValue {
            if accessibilityCheckFeedback != nil, accessibilityCheckFeedback != "Accessibility granted." {
                accessibilityCheckFeedback = "Accessibility granted."
            }
        } else if wasTrusted {
            accessibilityCheckFeedback = nil
        }
    }

    private func accessibilityCheckTimeLabel() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "HH:mm:ss"
        return formatter.string(from: nowProvider())
    }

    public func requestAccessibilityPermission(openSettingsIfUntrusted: Bool = false) {
        accessibilityPrompt()
        refreshAccessibilityStatus()
        if accessibilityTrusted {
            accessibilityCheckFeedback = "Accessibility granted."
            return
        }
        guard openSettingsIfUntrusted else { return }
        openAccessibilitySettings()
    }

    public func openAccessibilitySettings() {
        if openAccessibilitySettingsAction() {
            accessibilityCheckFeedback =
                "Opened Accessibility settings. Enable Refine Reed there (macOS may hide repeat prompts)."
        } else {
            accessibilityCheckFeedback =
                "Could not open System Settings. Open Privacy & Security → Accessibility and enable Refine Reed."
        }
    }

    public func clearHistory() {
        do {
            try historyStore.deleteAllHistory()
            refreshAll()
            historyMessage = "Local history and reports cleared."
        } catch {
            historyMessage = (error as? HistoryStoreError)?.message ?? error.localizedDescription
        }
    }
}
