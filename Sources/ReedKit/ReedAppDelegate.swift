import AppKit
import Foundation
import ReedCore

public enum LaunchPresentation {
    public static func needsSetup(accessibilityTrusted: Bool, hasAPIKey: Bool) -> Bool {
        !accessibilityTrusted || !hasAPIKey
    }

    public static func initialSection(accessibilityTrusted: Bool, hasAPIKey: Bool) -> AppSection {
        needsSetup(accessibilityTrusted: accessibilityTrusted, hasAPIKey: hasAPIKey) ? .settings : .insights
    }

    public static func reopenSection(
        accessibilityTrusted: Bool,
        hasAPIKey: Bool,
        currentSection: AppSection
    ) -> AppSection {
        needsSetup(accessibilityTrusted: accessibilityTrusted, hasAPIKey: hasAPIKey)
            ? .settings
            : currentSection
    }

    public static func shouldPromptForAccessibility(
        accessibilityTrusted: Bool,
        environment: [String: String]
    ) -> Bool {
        !accessibilityTrusted && environment["REED_SKIP_AX_PROMPT"] != "1"
    }

    public static func shouldPresentLaunchWindow(
        accessibilityTrusted: Bool,
        hasAPIKey: Bool,
        arguments: [String],
        environment: [String: String]
    ) -> Bool {
        if arguments.contains("--background") || environment["REED_LAUNCH_BACKGROUND"] == "1" {
            return needsSetup(accessibilityTrusted: accessibilityTrusted, hasAPIKey: hasAPIKey)
        }
        return true
    }

    public static func shouldRegisterLoginItem(isProbe: Bool, environment: [String: String]) -> Bool {
        !isProbe && environment["REED_SKIP_LOGIN_ITEM"] != "1"
    }

    /// Strictly hosted-CI test gate used by the packaged all-buttons verifier.
    public static func isForcedUntrustedForTest(environment: [String: String]) -> Bool {
        environment["REED_FORCE_UNTRUSTED_FOR_TEST"] == "1"
            && environment["GITHUB_ACTIONS"] == "true"
            && environment["RUNNER_ENVIRONMENT"] == "github-hosted"
    }

    /// Strictly hosted-CI test gate used by the packaged on-demand verifier.
    public static func isHostedTestOverrideEnabled(environment: [String: String]) -> Bool {
        environment["REED_TEST_OPENROUTER_OVERRIDE"] == "1"
            && environment["GITHUB_ACTIONS"] == "true"
            && environment["RUNNER_ENVIRONMENT"] == "github-hosted"
    }

    public static func hostedTestOverrides(environment: [String: String]) -> HostedTestOverrides {
        guard isHostedTestOverrideEnabled(environment: environment) else { return .none }
        let endpoint = environment["REED_TEST_OPENROUTER_ENDPOINT"].flatMap { raw -> URL? in
            guard let url = URL(string: raw), OpenRouterClient.isLoopbackHTTPEndpoint(url) else { return nil }
            return url
        }
        let trimmedKey = environment["REED_TEST_OPENROUTER_API_KEY"]?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let apiKey = trimmedKey.flatMap { $0.isEmpty ? nil : $0 }
        return HostedTestOverrides(openRouterEndpoint: endpoint, openRouterAPIKey: apiKey)
    }
}

public struct HostedTestOverrides: Equatable, Sendable {
    public let openRouterEndpoint: URL?
    public let openRouterAPIKey: String?

    public init(openRouterEndpoint: URL? = nil, openRouterAPIKey: String? = nil) {
        self.openRouterEndpoint = openRouterEndpoint
        self.openRouterAPIKey = openRouterAPIKey
    }

    public static let none = HostedTestOverrides()
}

final class HostedTestSecretStore: SecretStore {
    private let lock = NSLock()
    private var key: String?

    init(apiKey: String) {
        self.key = apiKey
    }

    func readAPIKey() throws -> String? {
        lock.lock()
        defer { lock.unlock() }
        return key
    }

    func writeAPIKey(_ key: String) throws {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        lock.lock()
        defer { lock.unlock() }
        self.key = trimmed.isEmpty ? nil : trimmed
    }

    func deleteAPIKey() throws {
        lock.lock()
        defer { lock.unlock() }
        key = nil
    }
}

@MainActor
public final class ReedAppDelegate: NSObject, NSApplicationDelegate {
    private let probeMode: Bool
    private let probeOutputPath: String?
    private let probeSeconds: Double

    private var configStore: ConfigStore!
    private var secretStore: SecretStore!
    private var historyStore: HistoryStore!
    private var coachingService: CoachingService!
    private var coordinator: SuggestionCoordinator?
    private var model: AppModel?
    private var surface: AXTextSurface!
    private var watcher: AccessibilityWatcher!
    private var cardController: SuggestionCardController?
    private var keyMonitor: SuggestionKeyMonitor?
    private var statusController: StatusBarController!
    private var windowController: ReedWindowController?
    private var coachingTimer: Timer?
    private var permissionTimer: Timer?
    private var didStartWatcher = false
    private var trustMonitor: AccessibilityTrustMonitor?
    private var watcherPhase: WatcherPhase = .idle
    private var statusAPIKeyPresent: Bool?
    private var statusStorageError = false
    private var pendingScheduledReportID: Int64?
    private var hasPendingScheduledMessage = false
    private var hostedStatePath: String?

    private var accessibilityTrusted: Bool {
        trustMonitor?.isTrusted ?? false
    }

    public init(
        probeMode: Bool = false,
        probeOutputPath: String? = nil,
        probeSeconds: Double = 1.5
    ) {
        self.probeMode = probeMode
        self.probeOutputPath = probeOutputPath
        self.probeSeconds = probeSeconds
        super.init()
    }

    public func applicationWillFinishLaunching(_ notification: Notification) {
        guard ReedAppPresentation.installsMainMenu(isProbe: probeMode) else { return }
        NSApp.setActivationPolicy(ReedAppPresentation.activationPolicy(isProbe: probeMode))
        ReedMainMenu.install(on: NSApp, settingsTarget: self)
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(ReedAppPresentation.activationPolicy(isProbe: probeMode))
        if ReedAppPresentation.installsMainMenu(isProbe: probeMode), NSApp.mainMenu == nil {
            ReedMainMenu.install(on: NSApp, settingsTarget: self)
        }
        configureApplication()
        applyFirstRunLaunchAtLoginDefaultIfNeeded()
        startWatcher()
        runCoachingTick()
        scheduleTimers()
        if probeMode {
            scheduleProbe()
        } else {
            presentLaunchWindow()
        }
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard !probeMode else { return false }
        trustMonitor?.refresh()
        let model = ensureModel()
        showWindow(
            section: LaunchPresentation.reopenSection(
                accessibilityTrusted: AccessibilityWatcher.isAccessibilityTrusted,
                hasAPIKey: model.hasAPIKey,
                currentSection: model.section
            )
        )
        return false
    }

    public func applicationDidBecomeActive(_ notification: Notification) {
        guard !probeMode else { return }
        trustMonitor?.refresh()
    }

    @objc public func showSettings(_ sender: Any?) {
        guard !probeMode else { return }
        showWindow(section: .settings)
    }

    public func applicationWillTerminate(_ notification: Notification) {
        coachingTimer?.invalidate()
        coachingTimer = nil
        permissionTimer?.invalidate()
        permissionTimer = nil
        keyMonitor?.stop()
        watcher?.stop()
        cardController?.hide()
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    private func scheduleTimers() {
        let timer = Timer(timeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.runCoachingTick()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        coachingTimer = timer

        let permission = Timer(timeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.pollAccessibilityPermission()
            }
        }
        RunLoop.main.add(permission, forMode: .common)
        permissionTimer = permission
    }

    private func configureApplication() {
        do {
            historyStore = try HistoryStore(url: HistoryStore.defaultURL())
        } catch {
            historyStore = try? HistoryStore(path: ":memory:")
        }
        coachingService = CoachingService(store: historyStore)
        configStore = UserDefaultsConfigStore()
        let environment = ProcessInfo.processInfo.environment
        if LaunchPresentation.isHostedTestOverrideEnabled(environment: environment),
            let statePath = environment["REED_TEST_STATE_FILE"], !statePath.isEmpty
        {
            hostedStatePath = statePath
        }
        let overrides = LaunchPresentation.hostedTestOverrides(environment: environment)
        if let apiKey = overrides.openRouterAPIKey {
            secretStore = HostedTestSecretStore(apiKey: apiKey)
        } else {
            secretStore = FileSecretStore()
        }
        trustMonitor = AccessibilityTrustMonitor(
            onRefresh: { [weak self] trusted in
                self?.model?.applyAccessibilityStatus(trusted)
            },
            onTrustChanged: { [weak self] trusted in
                guard let self else { return }
                if !self.didStartWatcher {
                    if trusted { self.startWatcher() }
                    return
                }
                self.watcher.syncAccessibilityTrust(isTrusted: trusted)
            },
            onStatusChange: { [weak self] in
                self?.statusController?.refresh()
            }
        )

        watcher = AccessibilityWatcher(policyProvider: { [weak self] in
            guard let self else { return ExclusionPolicy() }
            if self.probeMode {
                // The idle probe must never read a real frontmost app's field text.
                return ExclusionPolicy(excludedBundleIDs: ["*"])
            }
            let ids = self.configStore.load().excludedBundleIDs
            return ExclusionPolicy(excludedBundleIDs: ids.isEmpty ? ExclusionPolicy.defaultExcludedBundleIDs : ids)
        })
        surface = AXTextSurface(watcher: watcher)

        watcher.onFieldChanged = { [weak self] snapshot in
            self?.ensureModel().coordinator.fieldChanged(snapshot)
        }
        watcher.onSelectionChanged = { [weak self] range in
            self?.ensureModel().coordinator.selectionChanged(range)
        }
        watcher.onFocusLost = { [weak self] in
            self?.coordinator?.focusLost()
        }
        watcher.onDeferredCheckReady = { [weak self] snapshot in
            guard let coordinator = self?.coordinator, coordinator.phase == .idle else { return }
            coordinator.dispatch(.checkRequested(snapshot))
        }

        cardController = SuggestionCardController()
        cardController?.onOpenSettings = { [weak self] in
            guard let self else { return }
            self.coordinator?.dismissError()
            self.showWindow(section: .settings)
        }
        cardController?.onVisibilityChange = { [weak self] _ in
            self?.syncKeyMonitor()
        }
        statusController = StatusBarController()
        statusController.onMenuWillOpen = { [weak self] in
            self?.refreshStatusForMenuOpen()
        }
        statusController.onOpenInsights = { [weak self] in
            self?.showWindow(section: .insights)
        }
        statusController.onOpenCoaching = { [weak self] in
            self?.showWindow(section: .coaching)
        }
        statusController.onOpenSettings = { [weak self] in
            self?.showWindow(section: .settings)
        }
        statusController.onGenerateCoaching = { [weak self] in
            guard let self else { return }
            let model = self.ensureModel()
            model.generateCoachingNow()
            self.statusController.refresh()
            self.showWindow(section: .coaching)
        }
        statusController.statusProvider = { [weak self] in
            self?.statusText ?? "Ready · ⌃⇧Space"
        }
        statusController.needsAttentionProvider = { [weak self] in
            self?.needsAttention ?? false
        }
        statusController.refresh()
    }

    private func presentLaunchWindow() {
        let model = ensureModel()
        let environment = ProcessInfo.processInfo.environment
        let trusted = AccessibilityWatcher.isAccessibilityTrusted
        guard
            LaunchPresentation.shouldPresentLaunchWindow(
                accessibilityTrusted: trusted,
                hasAPIKey: model.hasAPIKey,
                arguments: CommandLine.arguments,
                environment: environment
            )
        else { return }
        showWindow(
            section: LaunchPresentation.initialSection(
                accessibilityTrusted: trusted,
                hasAPIKey: model.hasAPIKey
            ),
            resettingHistory: true
        )
        if LaunchPresentation.shouldPromptForAccessibility(
            accessibilityTrusted: trusted,
            environment: environment
        ) {
            model.requestAccessibilityPermission()
        }
    }

    private func applyFirstRunLaunchAtLoginDefaultIfNeeded() {
        guard
            !probeMode,
            LaunchPresentation.shouldRegisterLoginItem(
                isProbe: probeMode,
                environment: ProcessInfo.processInfo.environment
            ),
            let store = configStore
        else { return }
        let enroller = LaunchAtLoginFirstRunEnroller(
            configStore: store,
            controller: SystemLaunchAtLoginController()
        )
        enroller.applyIfNeeded(
            isPackagedApp: LaunchAtLoginDefaultPolicy.isRunningPackagedApplication(),
            isProbe: probeMode
        )
    }

    @discardableResult
    private func ensureModel() -> AppModel {
        if let model {
            return model
        }
        let overrides = LaunchPresentation.hostedTestOverrides(environment: ProcessInfo.processInfo.environment)
        let client = OpenRouterClient(
            transport: URLSessionTransport(),
            endpoint: overrides.openRouterEndpoint ?? OpenRouterClient.defaultEndpoint
        )
        let configStore = self.configStore!
        let secretStore = self.secretStore!
        let coordinator = SuggestionCoordinator(
            client: client,
            configProvider: { configStore.load() },
            apiKeyProvider: { try secretStore.readAPIKey() },
            surface: surface,
            history: historyStore,
            now: Date.init
        )
        self.coordinator = coordinator
        coordinator.onStateChange = { [weak self] phase in
            self?.handlePhaseChange(phase)
        }
        coordinator.onSuggestionApplied = { [weak self] _ in
            guard let self, let model = self.model else { return }
            model.refreshInsights()
            if model.section == .coaching {
                model.refreshCoaching()
            }
        }

        let model = AppModel(
            historyStore: historyStore,
            configStore: configStore,
            secretStore: secretStore,
            coordinator: coordinator,
            launchAtLoginController: SystemLaunchAtLoginController(),
            calendar: .current,
            now: Date.init,
            accessibilityProvider: { AccessibilityWatcher.isAccessibilityTrusted }
        )
        self.model = model
        model.onStatusRefresh = { [weak self] in
            guard let self else { return }
            if let model = self.model {
                self.statusAPIKeyPresent = model.hasAPIKey
                self.statusStorageError = false
            }
            self.statusController?.refresh()
        }
        trustMonitor?.refresh()
        statusAPIKeyPresent = model.hasAPIKey
        statusStorageError = false
        watcherPhase = coordinator.phase
        syncKeyMonitor()
        if hasPendingScheduledMessage {
            model.coachingMessage = "Your Sunday coaching report is ready."
            model.coachingMessageIsError = false
            if let id = pendingScheduledReportID {
                model.selectedReportID = id
            }
            pendingScheduledReportID = nil
            hasPendingScheduledMessage = false
        }
        return model
    }

    private func startWatcher() {
        guard !didStartWatcher else { return }
        watcher.start()
        didStartWatcher = watcher.isRunning
        statusController?.refresh()
    }

    private func pollAccessibilityPermission() {
        trustMonitor?.refresh()
    }

    private func runCoachingTick() {
        if let model {
            if model.scheduledCoachingTick() {
                statusController?.refresh()
            }
            return
        }
        do {
            guard let report = try coachingService.generateScheduledIfDue(now: Date(), calendar: .current) else {
                return
            }
            pendingScheduledReportID = report.id
            hasPendingScheduledMessage = true
            statusController?.refresh()
        } catch {
            // No window model exists yet; the next tick or window open retries scheduled work.
        }
    }

    private func handlePhaseChange(_ phase: WatcherPhase) {
        watcherPhase = phase
        model?.setWatcherPhase(phase)
        statusController?.refresh()

        guard let coordinator else { return }
        let snapshot = coordinator.activeSnapshot
        let anchor = snapshot?.caretRect ?? snapshot?.fieldFrame
        cardController?.update(phase: phase, coordinator: coordinator, anchor: anchor)
        syncKeyMonitor()
        writeHostedState(phase)
    }

    /// Hosted-CI-only state beacon gated by the same environment as the mock OpenRouter override.
    private func writeHostedState(_ phase: WatcherPhase) {
        guard let hostedStatePath else { return }
        let phaseName: String
        switch phase {
        case .idle:
            phaseName = "idle"
        case .notice:
            phaseName = "notice"
        case .checking:
            phaseName = "checking"
        case .suggesting:
            phaseName = "suggesting"
        case .clean:
            phaseName = "clean"
        case .error:
            phaseName = "error"
        }
        let payload: [String: Any] = [
            "phase": phaseName,
            "card_visible": cardController?.isVisible ?? false,
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]) else { return }
        try? data.write(to: URL(fileURLWithPath: hostedStatePath), options: .atomic)
    }

    private func syncKeyMonitor() {
        guard coordinator != nil else {
            keyMonitor?.stop()
            return
        }
        ensureKeyMonitor().start()
    }

    private func ensureKeyMonitor() -> SuggestionKeyMonitor {
        if let keyMonitor {
            return keyMonitor
        }
        let monitor = SuggestionKeyMonitor(
            cardVisibleProvider: { [weak self] in self?.cardController?.isVisible ?? false },
            phaseProvider: { [weak self] in self?.coordinator?.phase ?? .idle },
            canApplyProvider: { [weak self] in self?.coordinator?.canApply ?? false },
            actionHandler: { [weak self] action in
                self?.handleKeyAction(action)
            }
        )
        keyMonitor = monitor
        return monitor
    }

    private func handleKeyAction(_ action: SuggestionKeyAction) {
        switch action {
        case .apply:
            coordinator?.acceptSuggestion()
        case .dismiss:
            if let coordinator, case .error = coordinator.phase {
                coordinator.dismissError()
            } else {
                coordinator?.dismiss()
            }
        case .triggerCheck:
            coordinator?.triggerCheck()
        case .ignore:
            break
        }
    }

    private func showWindow(section: AppSection, resettingHistory: Bool = false) {
        trustMonitor?.refresh()
        let model = ensureModel()
        if windowController == nil {
            windowController = ReedWindowController(model: model)
        }
        if resettingHistory {
            windowController?.showInitial(section: section)
        } else {
            windowController?.show(section: section)
        }
    }

    private var statusText: String {
        if let model {
            return model.statusText
        }
        if !accessibilityTrusted {
            return "Accessibility needed"
        }
        if statusStorageError {
            return "Ready · Storage error"
        }
        switch watcherPhase {
        case .idle:
            guard let hasKey = statusAPIKeyPresent else { return "Ready · ⌃⇧Space" }
            return hasKey ? "Ready · ⌃⇧Space" : "Ready · Key needed"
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

    private var needsAttention: Bool {
        if let model {
            return model.needsAttention
        }
        if !accessibilityTrusted || statusAPIKeyPresent == false {
            return true
        }
        if case .error = watcherPhase {
            return true
        }
        return false
    }

    private func refreshStatusForMenuOpen() {
        trustMonitor?.refresh()
        if let model {
            model.refreshAPIKeyStatus()
            statusAPIKeyPresent = model.hasAPIKey
            statusStorageError = false
        } else {
            do {
                statusAPIKeyPresent = try secretStore.readAPIKey() != nil
                statusStorageError = false
            } catch {
                statusAPIKeyPresent = false
                statusStorageError = true
            }
        }
    }

    // MARK: - Idle memory probe

    private func scheduleProbe() {
        let path = probeOutputPath ?? "idle-rss.json"
        let delay = max(0.25, probeSeconds)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { exit(1) }
            let report = IdleProbeReport(
                metrics: ReedMemoryMetrics.sample(),
                idleSeconds: delay,
                statusItemCreated: self.statusController != nil,
                windowCreated: self.windowController != nil,
                watcherStarted: self.didStartWatcher,
                watcherRunning: self.watcher?.isRunning ?? false,
                accessibilityTrusted: AccessibilityWatcher.isAccessibilityTrusted,
                axAttachmentIsolated: self.probeMode
            )
            self.writeProbe(report.payload(), to: path)
            exit(report.passed ? 0 : 1)
        }
    }

    private func writeProbe(_ payload: [String: Any], to path: String) {
        let url = URL(fileURLWithPath: path)
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let data = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: url, options: .atomic)
        } catch {
            FileHandle.standardError.write(Data("idle probe write failed: \(error.localizedDescription)\n".utf8))
        }
    }
}
