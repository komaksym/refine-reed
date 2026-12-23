import AppKit
import Foundation
import ReedCore

@MainActor
public final class ReedAppDelegate: NSObject, NSApplicationDelegate {
    private let probeMode: Bool
    private let probeOutputPath: String?
    private let probeSeconds: Double

    private var configStore: ConfigStore!
    private var secretStore: SecretStore!
    private var historyStore: HistoryStore!
    private var coordinator: SuggestionCoordinator!
    private var model: AppModel!
    private var surface: AXTextSurface!
    private var watcher: AccessibilityWatcher!
    private var cardController: SuggestionCardController!
    private var overlayController: UnderlineOverlayController!
    private var keyMonitor: SuggestionKeyMonitor!
    private var statusController: StatusBarController!
    private var windowController: ReedWindowController?
    private var coachingTimer: Timer?
    private var permissionTimer: Timer?
    private var didStartWatcher = false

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

    public func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        configureApplication()

        if probeMode {
            scheduleProbe()
        } else {
            startWatcherIfTrusted()
            runCoachingTick()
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
    }

    public func applicationWillTerminate(_ notification: Notification) {
        coachingTimer?.invalidate()
        coachingTimer = nil
        permissionTimer?.invalidate()
        permissionTimer = nil
        keyMonitor?.stop()
        watcher?.stop()
        cardController?.hide()
        overlayController?.hide()
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    private func configureApplication() {
        do {
            historyStore = try HistoryStore(url: HistoryStore.defaultURL())
        } catch {
            historyStore = try? HistoryStore(path: ":memory:")
        }
        configStore = UserDefaultsConfigStore()
        secretStore = KeychainSecretStore()

        watcher = AccessibilityWatcher(policyProvider: { [weak self] in
            let ids = self?.configStore.load().excludedBundleIDs ?? ExclusionPolicy.defaultExcludedBundleIDs
            return ExclusionPolicy(excludedBundleIDs: ids)
        })
        surface = AXTextSurface(watcher: watcher)

        let client = OpenRouterClient(transport: URLSessionTransport())
        let configStore = self.configStore!
        let secretStore = self.secretStore!
        coordinator = SuggestionCoordinator(
            client: client,
            configProvider: { configStore.load() },
            apiKeyProvider: { try secretStore.readAPIKey() },
            surface: surface,
            history: historyStore,
            now: Date.init,
            debounceNanoseconds: 650_000_000
        )

        model = AppModel(
            historyStore: historyStore,
            configStore: configStore,
            secretStore: secretStore,
            coordinator: coordinator,
            launchAtLoginController: SystemLaunchAtLoginController(),
            calendar: .current,
            now: Date.init,
            accessibilityProvider: { AccessibilityWatcher.isAccessibilityTrusted }
        )

        coordinator.onStateChange = { [weak self] phase in
            self?.handlePhaseChange(phase)
        }
        coordinator.onSuggestionApplied = { [weak self] _ in
            guard let self else { return }
            self.model.refreshInsights()
            if self.model.section == .coaching {
                self.model.refreshCoaching()
            }
        }

        cardController = SuggestionCardController()
        cardController.onOpenSettings = { [weak self] in
            guard let self else { return }
            self.coordinator.dismissError()
            self.showWindow(section: .settings)
        }
        overlayController = UnderlineOverlayController()

        keyMonitor = SuggestionKeyMonitor(
            phaseProvider: { [weak self] in self?.coordinator.phase ?? .idle },
            canApplyProvider: { [weak self] in self?.coordinator.canApply ?? false },
            actionHandler: { [weak self] action in
                self?.handleKeyAction(action)
            }
        )
        cardController.onVisibilityChange = { [weak self] _ in
            self?.syncKeyMonitor()
        }

        watcher.onFieldChanged = { [weak self] snapshot in
            self?.coordinator.fieldChanged(snapshot)
        }
        watcher.onSelectionChanged = { [weak self] range in
            self?.coordinator.selectionChanged(range)
        }
        watcher.onFocusLost = { [weak self] in
            self?.coordinator.focusLost()
        }

        statusController = StatusBarController()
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
            self.model.generateCoachingNow()
            self.statusController.refresh()
            self.showWindow(section: .coaching)
        }
        statusController.statusProvider = { [weak self] in
            self?.model.statusText ?? "Watching"
        }
        statusController.needsAttentionProvider = { [weak self] in
            self?.model.needsAttention ?? false
        }
        statusController.refresh()
    }

    private func startWatcherIfTrusted() {
        guard !didStartWatcher, AccessibilityWatcher.isAccessibilityTrusted else { return }
        didStartWatcher = true
        model.refreshAccessibilityStatus()
        watcher.start()
        statusController.refresh()
    }

    private func pollAccessibilityPermission() {
        let trusted = AccessibilityWatcher.isAccessibilityTrusted
        if trusted != model.accessibilityTrusted {
            model.refreshAccessibilityStatus()
            statusController.refresh()
        }
        if trusted && !didStartWatcher {
            startWatcherIfTrusted()
        }
    }

    private func runCoachingTick() {
        if model.scheduledCoachingTick() {
            statusController.refresh()
        }
    }

    private func handlePhaseChange(_ phase: WatcherPhase) {
        model.setWatcherPhase(phase)
        statusController.refresh()

        let snapshot = coordinator.activeSnapshot
        let fallbackAnchor = snapshot?.caretRect ?? snapshot?.fieldFrame
        switch phase {
        case .suggesting(let suggestion):
            let spans = affectedSpans(for: suggestion)
            let affectedAnchor = UnderlineOverlayGeometry.affectedBounds(of: spans)
            cardController.update(
                phase: phase,
                coordinator: coordinator,
                anchor: affectedAnchor ?? fallbackAnchor,
                revealOnHover: affectedAnchor != nil
            )
            if spans.isEmpty {
                overlayController.hide()
            } else {
                overlayController.show(spans: spans) { [weak self] in
                    self?.cardController.reveal()
                }
            }
        case .error:
            overlayController.hide()
            cardController.update(phase: phase, coordinator: coordinator, anchor: fallbackAnchor)
        case .idle, .debouncing, .checking:
            overlayController.hide()
            cardController.update(phase: phase, coordinator: coordinator, anchor: fallbackAnchor)
        }
        syncKeyMonitor()
    }

    private func affectedSpans(for suggestion: Suggestion) -> [UnderlineSpan] {
        var spans: [UnderlineSpan] = []
        for edit in suggestion.edits {
            if edit.originalRange.length > 0 {
                let rects = surface.boundsForChange(edit.originalRange)
                if !rects.isEmpty {
                    spans.append(UnderlineSpan(range: edit.originalRange, kind: .removed, rects: rects))
                }
            } else {
                let range = NSRange(location: edit.location, length: 0)
                let rects = surface.boundsForChange(range)
                if !rects.isEmpty {
                    spans.append(UnderlineSpan(range: range, kind: .inserted, rects: rects))
                }
            }
        }
        return spans
    }

    private func syncKeyMonitor() {
        guard let keyMonitor, let cardController, let coordinator else { return }
        let active = SuggestionKeyScope.isActive(
            cardVisible: cardController.isVisible,
            phase: coordinator.phase,
            canApply: coordinator.canApply
        )
        if active {
            keyMonitor.start()
        } else {
            keyMonitor.stop()
        }
    }

    private func handleKeyAction(_ action: SuggestionKeyAction) {
        switch action {
        case .apply:
            coordinator.acceptSuggestion()
        case .dismiss:
            if case .error = coordinator.phase {
                coordinator.dismissError()
            } else {
                coordinator.dismiss()
            }
        case .ignore:
            break
        }
    }

    private func showWindow(section: AppSection) {
        if windowController == nil {
            windowController = ReedWindowController(model: model)
        }
        windowController?.show(section: section)
    }

    // MARK: - Idle memory probe

    private func scheduleProbe() {
        let path = probeOutputPath ?? "idle-rss.json"
        let delay = max(0.25, probeSeconds)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { exit(1) }
            let metrics = ReedMemoryMetrics.sample()
            let limitMB = 50.0
            let passed = metrics.physFootprintMB < limitMB
            let payload: [String: Any] = [
                "pid": Int(ProcessInfo.processInfo.processIdentifier),
                "idle_seconds": delay,
                "gate_metric": "phys_footprint < 50 MB (Activity Monitor memory)",
                "limit_mb": limitMB,
                "phys_footprint_bytes": metrics.physFootprintBytes,
                "phys_footprint_mb": (metrics.physFootprintMB * 100).rounded() / 100,
                "resident_size_bytes": metrics.residentSizeBytes,
                "resident_size_mb": (metrics.residentSizeMB * 100).rounded() / 100,
                "resident_note": "resident_size / RSS includes shared macOS frameworks mapped into the process",
                "status_item_created": self.statusController != nil,
                "window_created": self.windowController != nil,
                "watcher_started": self.didStartWatcher,
                "passed": passed,
            ]
            writeProbe(payload, to: path)
            exit(passed ? 0 : 1)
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
