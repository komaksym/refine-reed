import AppKit
import Carbon
import Foundation
import ReedCore
import Testing

@testable import ReedKit

private final class NoopSuggestionClient: SuggestionCompleting {
    func suggest(
        config: AppConfig,
        apiKey: String,
        text: String,
        language: ProofreadingLanguage
    ) async throws -> SuggestionPayload? {
        nil
    }
}

private final class NoopSurface: TextEditingSurface {
    func currentSnapshot() -> FieldSnapshot? { nil }
    func replaceText(with newText: String, selection: NSRange) -> Bool { false }
}

@MainActor
private final class FakeSuggestionHotKeyDriver: SuggestionHotKeyDriver {
    private final class Token {
        let hotKey: SuggestionHotKey

        init(_ hotKey: SuggestionHotKey) {
            self.hotKey = hotKey
        }
    }

    var acceptsHandler = true
    var failingIDs: Set<SuggestionHotKeyID> = []
    private(set) var handler: ((SuggestionHotKeyID) -> Bool)?
    private(set) var installAttempts = 0
    private(set) var removeHandlerCount = 0
    private(set) var registrationAttempts: [SuggestionHotKey] = []
    private var activeTokens: [Token] = []
    private(set) var unregisteredHotKeys: [SuggestionHotKey] = []

    var activeHotKeys: [SuggestionHotKey] {
        activeTokens.map(\.hotKey).sorted { $0.keyCode < $1.keyCode }
    }

    var isHandlerInstalled: Bool { handler != nil }

    func isActive(_ hotKey: SuggestionHotKey) -> Bool {
        activeTokens.contains { $0.hotKey == hotKey }
    }

    func installHandler(_ handler: @escaping (SuggestionHotKeyID) -> Bool) -> Bool {
        installAttempts += 1
        guard acceptsHandler, self.handler == nil else { return false }
        self.handler = handler
        return true
    }

    func register(_ hotKey: SuggestionHotKey) -> AnyObject? {
        registrationAttempts.append(hotKey)
        guard !failingIDs.contains(hotKey.id) else { return nil }
        let token = Token(hotKey)
        activeTokens.append(token)
        return token
    }

    func unregister(_ token: AnyObject) {
        guard let token = token as? Token,
            let index = activeTokens.firstIndex(where: { $0 === token })
        else { return }
        unregisteredHotKeys.append(activeTokens.remove(at: index).hotKey)
    }

    func removeHandler() {
        guard handler != nil else { return }
        handler = nil
        removeHandlerCount += 1
    }

    func send(_ id: SuggestionHotKeyID) -> Bool {
        handler?(id) ?? false
    }
}

@Suite("Native overlay card and scoped keyboard")
@MainActor
struct NativeOverlayKeyboardTests {
    private func makeSuggestion(
        original: String = "Lubie kawe.",
        suggested: String = "Lubię kawę.",
        category: MistakeCategory = .spelling
    ) -> Suggestion {
        Suggestion(
            original: original,
            suggested: suggested,
            explanation: "Added the missing diacritics.",
            category: category,
            edits: TextDiff.edits(original: original, suggestion: suggested),
            selection: NSRange(location: original.utf16.count, length: 0),
            revision: 1
        )
    }

    private func makeCoordinator() throws -> SuggestionCoordinator {
        let history = try HistoryStore(path: ":memory:")
        return SuggestionCoordinator(
            client: NoopSuggestionClient(),
            configProvider: { AppConfig(modelID: "google/gemma-4-26b-a4b-it") },
            apiKeyProvider: { "fixture-key-not-real" },
            surface: NoopSurface(),
            history: history,
            now: { makeDate(2026, 12, 23, 12) },
            cleanDismissNanoseconds: 60_000_000
        )
    }

    @Test(
        "Tab applies only for actionable suggestions; Esc dismisses any visible card state; Control+Shift+Space always checks"
    )
    func keyRoutingRequiresActionableSuggestion() {
        let suggestion = makeSuggestion()
        let suggesting = WatcherPhase.suggesting(suggestion)
        let triggerModifiers: NSEvent.ModifierFlags = [.control, .shift]

        #expect(SuggestionKeyRouter.action(keyCode: 48, modifiers: [], phase: suggesting, canApply: true) == .apply)
        #expect(SuggestionKeyRouter.action(keyCode: 53, modifiers: [], phase: suggesting, canApply: true) == .dismiss)
        #expect(SuggestionKeyRouter.action(keyCode: 48, modifiers: [], phase: suggesting, canApply: false) == .ignore)
        #expect(SuggestionKeyRouter.action(keyCode: 53, modifiers: [], phase: suggesting, canApply: false) == .dismiss)

        #expect(SuggestionKeyRouter.triggerKeyCode == UInt16(kVK_Space))
        #expect(SuggestionKeyRouter.triggerModifiers == triggerModifiers)
        for phase in [WatcherPhase.idle, .notice(.tooShort), .checking, suggesting, .clean, .error(.missingAPIKey)] {
            #expect(
                SuggestionKeyRouter.action(
                    keyCode: UInt16(kVK_Space), modifiers: triggerModifiers, phase: phase, canApply: false
                ) == .triggerCheck
            )
            #expect(
                SuggestionKeyRouter.action(
                    keyCode: UInt16(kVK_Space), modifiers: triggerModifiers, phase: phase, canApply: true
                ) == .triggerCheck
            )
        }
        for wrong in [
            NSEvent.ModifierFlags.control, .shift, [.control, .shift, .option], [.control, .shift, .command],
            [.shift, .control, .option, .command],
        ] {
            #expect(
                SuggestionKeyRouter.action(
                    keyCode: UInt16(kVK_Space), modifiers: wrong, phase: suggesting, canApply: true
                ) == .ignore
            )
        }
        #expect(
            SuggestionKeyRouter.action(
                keyCode: UInt16(kVK_ANSI_C), modifiers: .option, phase: suggesting, canApply: true
            ) == .ignore
        )
        #expect(
            SuggestionKeyRouter.action(keyCode: 48, modifiers: triggerModifiers, phase: .idle, canApply: true)
                == .ignore
        )

        #expect(
            SuggestionKeyRouter.action(keyCode: 48, modifiers: [.shift], phase: suggesting, canApply: true) == .ignore)
        #expect(
            SuggestionKeyRouter.action(keyCode: 48, modifiers: [.command], phase: suggesting, canApply: true) == .ignore
        )
        #expect(
            SuggestionKeyRouter.action(keyCode: 48, modifiers: [.option], phase: suggesting, canApply: true) == .ignore)
        #expect(
            SuggestionKeyRouter.action(keyCode: 48, modifiers: [.control], phase: suggesting, canApply: true) == .ignore
        )
        #expect(
            SuggestionKeyRouter.action(keyCode: 53, modifiers: [.shift], phase: suggesting, canApply: true) == .ignore)
        #expect(
            SuggestionKeyRouter.action(keyCode: 53, modifiers: [.command], phase: suggesting, canApply: true) == .ignore
        )
        #expect(SuggestionKeyRouter.action(keyCode: 36, modifiers: [], phase: suggesting, canApply: true) == .ignore)

        #expect(SuggestionKeyRouter.action(keyCode: 48, modifiers: [], phase: .idle, canApply: true) == .ignore)
        #expect(SuggestionKeyRouter.action(keyCode: 53, modifiers: [], phase: .idle, canApply: true) == .ignore)

        for phase in [WatcherPhase.notice(.tooShort), .checking, .clean] {
            #expect(SuggestionKeyRouter.action(keyCode: 48, modifiers: [], phase: phase, canApply: true) == .ignore)
            #expect(SuggestionKeyRouter.action(keyCode: 53, modifiers: [], phase: phase, canApply: true) == .dismiss)
        }

        #expect(
            SuggestionKeyRouter.action(keyCode: 53, modifiers: [], phase: .error(.missingAPIKey), canApply: false)
                == .dismiss
        )
        #expect(
            SuggestionKeyRouter.action(keyCode: 48, modifiers: [], phase: .error(.missingAPIKey), canApply: false)
                == .ignore
        )
    }

    @Test("Control+Shift+Space is always active while Tab and Esc stay scoped to a visible card")
    func keyScopeActivation() {
        let suggestion = makeSuggestion()
        #expect(
            SuggestionKeyScope.actions(cardVisible: false, phase: .suggesting(suggestion), canApply: true)
                == [.triggerCheck]
        )
        #expect(
            SuggestionKeyScope.actions(cardVisible: true, phase: .suggesting(suggestion), canApply: true)
                == [.triggerCheck, .apply, .dismiss]
        )
        #expect(
            SuggestionKeyScope.actions(cardVisible: true, phase: .suggesting(suggestion), canApply: false)
                == [.triggerCheck, .dismiss]
        )
        #expect(
            SuggestionKeyScope.actions(cardVisible: false, phase: .suggesting(suggestion), canApply: false)
                == [.triggerCheck]
        )
        #expect(SuggestionKeyScope.actions(cardVisible: false, phase: .idle, canApply: false) == [.triggerCheck])
        #expect(SuggestionKeyScope.actions(cardVisible: true, phase: .idle, canApply: true) == [.triggerCheck])
        #expect(SuggestionKeyScope.actions(cardVisible: false, phase: .checking, canApply: true) == [.triggerCheck])
        #expect(
            SuggestionKeyScope.actions(cardVisible: true, phase: .checking, canApply: true)
                == [.triggerCheck, .dismiss]
        )
        #expect(
            SuggestionKeyScope.actions(cardVisible: true, phase: .notice(.tooShort), canApply: false)
                == [.triggerCheck, .dismiss]
        )
        #expect(
            SuggestionKeyScope.actions(cardVisible: false, phase: .notice(.tooShort), canApply: false)
                == [.triggerCheck]
        )
        #expect(SuggestionKeyScope.actions(cardVisible: false, phase: .clean, canApply: false) == [.triggerCheck])
        #expect(
            SuggestionKeyScope.actions(cardVisible: true, phase: .clean, canApply: false)
                == [.triggerCheck, .dismiss]
        )
        #expect(
            SuggestionKeyScope.actions(cardVisible: false, phase: .error(.missingAPIKey), canApply: false)
                == [.triggerCheck]
        )
        #expect(
            SuggestionKeyScope.actions(cardVisible: true, phase: .error(.missingAPIKey), canApply: false)
                == [.triggerCheck, .dismiss]
        )
        #expect(SuggestionKeyScope.isActive(cardVisible: false, phase: .idle, canApply: false))
        #expect(SuggestionKeyScope.isActive(cardVisible: true, phase: .suggesting(suggestion), canApply: false))
        #expect(SuggestionKeyScope.isActive(cardVisible: false, phase: .clean, canApply: false))
        #expect(SuggestionKeyScope.isActive(cardVisible: true, phase: .checking, canApply: true))
    }

    @Test("Trigger hotkey stays registered in every phase and consumes without stopping the monitor")
    func triggerHotKeyStaysRegisteredInEveryPhase() {
        let suggestion = makeSuggestion()
        var phase: WatcherPhase = .idle
        var cardVisible = false
        var actions: [SuggestionKeyAction] = []
        let driver = FakeSuggestionHotKeyDriver()
        let monitor = SuggestionKeyMonitor(
            cardVisibleProvider: { cardVisible },
            phaseProvider: { phase },
            canApplyProvider: { true },
            actionHandler: { action in
                actions.append(action)
                if phase == .idle {
                    phase = .checking
                    cardVisible = true
                }
            },
            driver: driver
        )
        defer { monitor.stop() }

        monitor.start()
        #expect(monitor.isMonitoring)
        #expect(driver.activeHotKeys == [SuggestionHotKey.triggerCheck])
        #expect(SuggestionHotKey.triggerCheck.keyCode == UInt32(kVK_Space))
        #expect(SuggestionHotKey.triggerCheck.modifiers == UInt32(controlKey | shiftKey))
        #expect(SuggestionHotKey.tab.keyCode == 48)
        #expect(SuggestionHotKey.tab.modifiers == 0)
        #expect(SuggestionHotKey.escape.keyCode == 53)
        #expect(SuggestionHotKey.escape.modifiers == 0)
        #expect(driver.activeHotKeys.allSatisfy { $0.id.signature == SuggestionHotKey.signature })

        #expect(driver.send(SuggestionHotKey.triggerCheck.id))
        #expect(actions == [.triggerCheck])
        #expect(monitor.isMonitoring)
        #expect(driver.isActive(.triggerCheck))
        #expect(driver.isActive(.escape))
        #expect(!driver.isActive(.tab))
        #expect(driver.isHandlerInstalled)

        #expect(!driver.send(SuggestionHotKeyID(signature: 0x4E4F_5045, id: 99)))
        #expect(actions == [.triggerCheck])

        for phaseValue in [
            WatcherPhase.notice(.tooShort), .checking, .suggesting(suggestion), .clean, .error(.missingAPIKey), .idle,
        ] {
            phase = phaseValue
            cardVisible = false
            monitor.start()
            #expect(monitor.isMonitoring)
            #expect(driver.isActive(.triggerCheck))
            #expect(!driver.isActive(.tab))
            #expect(!driver.isActive(.escape))
            #expect(driver.installAttempts == 1)
        }
    }

    @Test("Tab and Esc register only while the card is visible and reconcile as phase changes")
    func scopedTabAndEscRegisterOnlyWhileCardVisible() {
        let suggestion = makeSuggestion()
        var phase: WatcherPhase = .idle
        var cardVisible = false
        var canApply = true
        var actions: [SuggestionKeyAction] = []
        let driver = FakeSuggestionHotKeyDriver()
        let monitor = SuggestionKeyMonitor(
            cardVisibleProvider: { cardVisible },
            phaseProvider: { phase },
            canApplyProvider: { canApply },
            actionHandler: { action in
                actions.append(action)
                switch action {
                case .triggerCheck:
                    if phase == .idle {
                        phase = .checking
                        cardVisible = true
                    } else {
                        phase = .idle
                        cardVisible = false
                    }
                case .apply, .dismiss:
                    phase = .idle
                    cardVisible = false
                case .ignore:
                    break
                }
            },
            driver: driver
        )
        defer { monitor.stop() }

        monitor.start()
        #expect(monitor.isMonitoring)
        #expect(driver.activeHotKeys == [SuggestionHotKey.triggerCheck])
        #expect(driver.installAttempts == 1)

        #expect(!driver.send(SuggestionHotKey.tab.id))
        #expect(!driver.send(SuggestionHotKey.escape.id))
        #expect(actions.isEmpty)

        #expect(driver.send(SuggestionHotKey.triggerCheck.id))
        #expect(actions == [.triggerCheck])
        #expect(phase == .checking)
        #expect(monitor.isMonitoring)
        #expect(driver.isActive(.triggerCheck))
        #expect(driver.isActive(.escape))
        #expect(!driver.isActive(.tab))

        phase = .suggesting(suggestion)
        canApply = true
        monitor.start()
        #expect(driver.isActive(.triggerCheck))
        #expect(driver.isActive(.tab))
        #expect(driver.isActive(.escape))

        #expect(driver.send(SuggestionHotKey.tab.id))
        #expect(actions == [.triggerCheck, .apply])
        #expect(phase == .idle)
        #expect(monitor.isMonitoring)
        #expect(driver.activeHotKeys == [SuggestionHotKey.triggerCheck])

        #expect(driver.send(SuggestionHotKey.triggerCheck.id))
        #expect(phase == .checking)
        #expect(actions == [.triggerCheck, .apply, .triggerCheck])
        #expect(driver.send(SuggestionHotKey.escape.id))
        #expect(actions == [.triggerCheck, .apply, .triggerCheck, .dismiss])
        #expect(phase == .idle)
        #expect(monitor.isMonitoring)
        #expect(driver.activeHotKeys == [SuggestionHotKey.triggerCheck])
        #expect(driver.installAttempts == 1)
        #expect(driver.removeHandlerCount == 0)
    }

    @Test("Changing enabled edits reconciles Tab immediately while trigger and Esc stay scoped")
    func scopedHotKeysReconcile() {
        let suggestion = makeSuggestion()
        var phase: WatcherPhase = .suggesting(suggestion)
        var cardVisible = true
        var canApply = false
        var actions: [SuggestionKeyAction] = []
        let driver = FakeSuggestionHotKeyDriver()
        let monitor = SuggestionKeyMonitor(
            cardVisibleProvider: { cardVisible },
            phaseProvider: { phase },
            canApplyProvider: { canApply },
            actionHandler: { actions.append($0) },
            driver: driver
        )
        defer { monitor.stop() }

        monitor.start()
        #expect(monitor.isMonitoring)
        #expect(driver.activeHotKeys == [SuggestionHotKey.triggerCheck, SuggestionHotKey.escape])
        #expect(
            driver.registrationAttempts.map(\.id) == [SuggestionHotKey.triggerCheck.id, SuggestionHotKey.escape.id]
        )
        #expect(!driver.send(SuggestionHotKey.tab.id))
        #expect(actions.isEmpty)

        canApply = true
        monitor.start()
        #expect(monitor.isMonitoring)
        #expect(
            driver.activeHotKeys
                == [SuggestionHotKey.tab, SuggestionHotKey.triggerCheck, SuggestionHotKey.escape]
        )
        #expect(driver.installAttempts == 1)
        #expect(driver.unregisteredHotKeys.isEmpty)

        canApply = false
        monitor.start()
        #expect(monitor.isMonitoring)
        #expect(driver.activeHotKeys == [SuggestionHotKey.triggerCheck, SuggestionHotKey.escape])
        #expect(driver.unregisteredHotKeys == [SuggestionHotKey.tab])
        #expect(driver.removeHandlerCount == 0)
        #expect(driver.installAttempts == 1)

        cardVisible = false
        monitor.start()
        #expect(monitor.isMonitoring)
        #expect(driver.activeHotKeys == [SuggestionHotKey.triggerCheck])
        #expect(driver.unregisteredHotKeys == [SuggestionHotKey.tab, SuggestionHotKey.escape])
        #expect(!driver.send(SuggestionHotKey.escape.id))
        #expect(!driver.send(SuggestionHotKey.tab.id))
        #expect(driver.send(SuggestionHotKey.triggerCheck.id))
        #expect(actions == [.triggerCheck])

        phase = .idle
        monitor.start()
        #expect(monitor.isMonitoring)
        #expect(driver.activeHotKeys == [SuggestionHotKey.triggerCheck])
        monitor.stop()
        monitor.stop()
        #expect(!monitor.isMonitoring)
        #expect(driver.activeHotKeys.isEmpty)
        #expect(driver.removeHandlerCount == 1)
    }

    @Test("Unavailable hotkeys roll back and leave the card click-only until retried")
    func unavailableHotKeysRollBack() {
        let suggestion = makeSuggestion()
        var phase: WatcherPhase = .suggesting(suggestion)
        var cardVisible = true
        var actions: [SuggestionKeyAction] = []
        let driver = FakeSuggestionHotKeyDriver()
        let monitor = SuggestionKeyMonitor(
            cardVisibleProvider: { cardVisible },
            phaseProvider: { phase },
            canApplyProvider: { true },
            actionHandler: { action in
                actions.append(action)
                if action == .apply {
                    phase = .idle
                    cardVisible = false
                }
            },
            driver: driver
        )

        driver.acceptsHandler = false
        monitor.start()
        #expect(!monitor.isMonitoring)
        #expect(driver.installAttempts == 1)
        #expect(driver.registrationAttempts.isEmpty)
        #expect(driver.activeHotKeys.isEmpty)
        #expect(!driver.isHandlerInstalled)
        #expect(driver.removeHandlerCount == 0)
        #expect(actions.isEmpty)

        driver.acceptsHandler = true
        let expectedAttempts: [(SuggestionHotKeyID, Int)] = [
            (SuggestionHotKey.triggerCheck.id, 1),
            (SuggestionHotKey.tab.id, 2),
            (SuggestionHotKey.escape.id, 3),
        ]
        for (failingID, attemptCount) in expectedAttempts {
            let rollbackDriver = FakeSuggestionHotKeyDriver()
            rollbackDriver.failingIDs = [failingID]
            var rollbackActions: [SuggestionKeyAction] = []
            let rollbackMonitor = SuggestionKeyMonitor(
                cardVisibleProvider: { true },
                phaseProvider: { .suggesting(suggestion) },
                canApplyProvider: { true },
                actionHandler: { rollbackActions.append($0) },
                driver: rollbackDriver
            )
            rollbackMonitor.start()
            #expect(!rollbackMonitor.isMonitoring)
            #expect(rollbackDriver.activeHotKeys.isEmpty)
            #expect(!rollbackDriver.isHandlerInstalled)
            #expect(rollbackDriver.removeHandlerCount == 1)
            #expect(rollbackActions.isEmpty)
            #expect(rollbackDriver.registrationAttempts.count == attemptCount)
        }

        driver.failingIDs = []
        monitor.start()
        #expect(monitor.isMonitoring)
        #expect(
            driver.activeHotKeys
                == [SuggestionHotKey.tab, SuggestionHotKey.triggerCheck, SuggestionHotKey.escape]
        )
        #expect(driver.isHandlerInstalled)
        #expect(driver.send(SuggestionHotKey.tab.id))
        #expect(actions == [.apply])
        #expect(monitor.isMonitoring)
        #expect(driver.activeHotKeys == [SuggestionHotKey.triggerCheck])
    }

    @Test("Real Carbon hotkey driver registers Control+Shift+Space and scoped Tab/Esc cleanly without paramErr")
    func realCarbonHotKeyDriverRegistersCleanly() {
        let suggestion = makeSuggestion()
        var phase: WatcherPhase = .idle
        var cardVisible = false
        let monitor = SuggestionKeyMonitor(
            cardVisibleProvider: { cardVisible },
            phaseProvider: { phase },
            canApplyProvider: { true },
            actionHandler: { _ in }
        )
        defer { monitor.stop() }

        monitor.start()
        #expect(monitor.isMonitoring)

        phase = .checking
        cardVisible = true
        monitor.start()
        #expect(monitor.isMonitoring)

        phase = .suggesting(suggestion)
        monitor.start()
        #expect(monitor.isMonitoring)

        phase = .clean
        monitor.start()
        #expect(monitor.isMonitoring)

        phase = .idle
        cardVisible = false
        monitor.start()
        #expect(monitor.isMonitoring)

        monitor.stop()
        #expect(!monitor.isMonitoring)
    }

    @Test("Card positions above the anchor, clamps to screen and caps long content")
    func cardLayout() {
        let visible = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let anchor = CGRect(x: 400, y: 300, width: 120, height: 20)
        let size = CGSize(width: 420, height: 160)
        let frame = SuggestionCardLayout.positionedFrame(size: size, anchor: anchor, visible: visible)
        #expect(frame.minY == anchor.maxY + SuggestionCardLayout.gap)
        #expect(frame.midX == anchor.midX)
        #expect(frame.maxX <= visible.maxX - SuggestionCardLayout.margin)

        let nearTop = CGRect(x: 400, y: 760, width: 120, height: 20)
        let below = SuggestionCardLayout.positionedFrame(size: size, anchor: nearTop, visible: visible)
        #expect(below.maxY == nearTop.minY - SuggestionCardLayout.gap)
        #expect(below.maxY <= visible.maxY - SuggestionCardLayout.margin)

        let rightEdge = CGRect(x: 960, y: 300, width: 30, height: 20)
        let clamped = SuggestionCardLayout.positionedFrame(size: size, anchor: rightEdge, visible: visible)
        #expect(clamped.maxX <= visible.maxX - SuggestionCardLayout.margin)
        #expect(clamped.minX >= visible.minX + SuggestionCardLayout.margin)

        let fitted = SuggestionCardLayout.fittedSize(preferredWidth: 420, naturalHeight: 1200, visible: visible)
        #expect(fitted.width <= 420)
        #expect(fitted.height <= visible.height - 2 * SuggestionCardLayout.margin)
        let wideVisible = CGRect(x: 0, y: 0, width: 380, height: 400)
        let narrow = SuggestionCardLayout.fittedSize(preferredWidth: 420, naturalHeight: 90, visible: wideVisible)
        #expect(narrow.width <= wideVisible.width - 2 * SuggestionCardLayout.margin)
    }

    @Test("Card shows pending, suggestion, clean and error states then hides when idle")
    func cardLifecycle() throws {
        let coordinator = try makeCoordinator()
        let suggestion = makeSuggestion()
        let anchor = CGRect(x: 300, y: 300, width: 140, height: 20)
        let visible = CGRect(x: 0, y: 0, width: 1200, height: 800)
        let controller = SuggestionCardController(
            presentsWindows: false,
            visibleFrameProvider: { visible }
        )
        var changes: [Bool] = []
        controller.onVisibilityChange = { changes.append($0) }
        #expect(!controller.isVisible)

        controller.update(phase: .checking, coordinator: coordinator, anchor: anchor)
        #expect(controller.isVisible)
        #expect(controller.lastPresentation == nil)
        #expect(changes == [true])
        let frame = try #require(controller.lastFrame)
        #expect(frame.minY == anchor.maxY + SuggestionCardLayout.gap)
        #expect(frame.midX == anchor.midX)
        #expect(frame.width == SuggestionCardLayout.compactWidth)

        controller.update(phase: .suggesting(suggestion), coordinator: coordinator, anchor: anchor)
        #expect(controller.isVisible)
        #expect(controller.lastPresentation != nil)
        #expect(controller.lastFrame?.width == SuggestionCardLayout.preferredWidth)
        #expect(changes == [true])

        controller.update(phase: .clean, coordinator: coordinator, anchor: anchor)
        #expect(controller.isVisible)
        #expect(controller.lastPresentation == nil)
        #expect(controller.lastFrame?.width == SuggestionCardLayout.compactWidth)
        #expect(changes == [true])

        controller.update(phase: .error(.missingAPIKey), coordinator: coordinator, anchor: anchor)
        #expect(controller.isVisible)
        #expect(controller.lastFrame?.width == SuggestionCardLayout.preferredWidth)
        #expect(changes == [true])

        controller.update(phase: .idle, coordinator: coordinator, anchor: anchor)
        #expect(!controller.isVisible)
        #expect(controller.lastFrame == nil)
        #expect(changes == [true, false])

        controller.update(phase: .checking, coordinator: coordinator, anchor: anchor)
        #expect(controller.isVisible)
        #expect(changes == [true, false, true])
        controller.hide()
        #expect(!controller.isVisible)
        #expect(changes == [true, false, true, false])
        controller.hide()
        #expect(changes == [true, false, true, false])
    }
}
