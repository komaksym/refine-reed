import AppKit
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

@Suite("Native overlay, hover card and scoped keyboard")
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
            now: { makeDate(2026, 12, 23, 12) }
        )
    }

    @Test("Plain Tab applies only when enabled; Esc always dismisses suggestions and errors")
    func keyRoutingRequiresActionableSuggestion() {
        let suggestion = makeSuggestion()
        let suggesting = WatcherPhase.suggesting(suggestion)

        #expect(SuggestionKeyRouter.action(keyCode: 48, modifiers: [], phase: suggesting, canApply: true) == .apply)
        #expect(SuggestionKeyRouter.action(keyCode: 53, modifiers: [], phase: suggesting, canApply: true) == .dismiss)
        #expect(SuggestionKeyRouter.action(keyCode: 48, modifiers: [], phase: suggesting, canApply: false) == .ignore)
        #expect(SuggestionKeyRouter.action(keyCode: 53, modifiers: [], phase: suggesting, canApply: false) == .dismiss)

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

        for phase in [WatcherPhase.idle, .debouncing, .checking] {
            #expect(SuggestionKeyRouter.action(keyCode: 48, modifiers: [], phase: phase, canApply: true) == .ignore)
            #expect(SuggestionKeyRouter.action(keyCode: 53, modifiers: [], phase: phase, canApply: true) == .ignore)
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

    @Test("Key scope grants only Tab and Esc actions for a visible suggestion or error")
    func keyScopeActivation() {
        let suggestion = makeSuggestion()
        #expect(
            SuggestionKeyScope.actions(cardVisible: false, phase: .suggesting(suggestion), canApply: true)
                == []
        )
        #expect(
            SuggestionKeyScope.actions(cardVisible: true, phase: .suggesting(suggestion), canApply: true)
                == [.apply, .dismiss]
        )
        #expect(
            SuggestionKeyScope.actions(cardVisible: true, phase: .suggesting(suggestion), canApply: false)
                == [.dismiss]
        )
        #expect(SuggestionKeyScope.actions(cardVisible: false, phase: .idle, canApply: false) == [])
        #expect(SuggestionKeyScope.actions(cardVisible: true, phase: .checking, canApply: true) == [])
        #expect(
            SuggestionKeyScope.actions(cardVisible: true, phase: .error(.missingAPIKey), canApply: false)
                == [.dismiss]
        )
        #expect(!SuggestionKeyScope.isActive(cardVisible: false, phase: .suggesting(suggestion), canApply: true))
        #expect(SuggestionKeyScope.isActive(cardVisible: true, phase: .suggesting(suggestion), canApply: true))
        #expect(SuggestionKeyScope.isActive(cardVisible: true, phase: .suggesting(suggestion), canApply: false))
        #expect(!SuggestionKeyScope.isActive(cardVisible: false, phase: .idle, canApply: false))
        #expect(!SuggestionKeyScope.isActive(cardVisible: true, phase: .checking, canApply: true))
        #expect(SuggestionKeyScope.isActive(cardVisible: true, phase: .error(.missingAPIKey), canApply: false))
    }

    @Test("Scoped hotkeys register only plain Tab and Esc and consume one action before stopping")
    func scopedHotKeysConsumeOnce() throws {
        let suggestion = makeSuggestion()
        var phase: WatcherPhase = .suggesting(suggestion)
        let canApply = true
        var actions: [SuggestionKeyAction] = []
        let driver = FakeSuggestionHotKeyDriver()
        var monitorRef: SuggestionKeyMonitor?
        var monitoringAtAction = true
        var activeCountAtAction = -1
        var removalsAtAction = -1
        let monitor = SuggestionKeyMonitor(
            phaseProvider: { phase },
            canApplyProvider: { canApply },
            actionHandler: { action in
                actions.append(action)
                monitoringAtAction = monitorRef?.isMonitoring ?? true
                activeCountAtAction = driver.activeHotKeys.count
                removalsAtAction = driver.removeHandlerCount
            },
            driver: driver
        )
        monitorRef = monitor

        #expect(!monitor.isMonitoring)
        #expect(!driver.isHandlerInstalled)
        monitor.start()
        monitor.start()
        #expect(monitor.isMonitoring)
        #expect(driver.installAttempts == 1)
        #expect(driver.activeHotKeys == [SuggestionHotKey.tab, SuggestionHotKey.escape])
        #expect(driver.activeHotKeys.allSatisfy { $0.modifiers == 0 })
        #expect(SuggestionHotKey.tab.keyCode == 48)
        #expect(SuggestionHotKey.escape.keyCode == 53)
        #expect(driver.activeHotKeys.allSatisfy { $0.id.signature == SuggestionHotKey.signature })
        #expect(actions.isEmpty)

        #expect(!driver.send(SuggestionHotKeyID(signature: 0x4E4F_5045, id: 99)))
        #expect(actions.isEmpty)
        #expect(monitor.isMonitoring)

        let staleHandler = try #require(driver.handler)
        #expect(driver.send(SuggestionHotKey.tab.id))
        #expect(actions == [.apply])
        #expect(!monitoringAtAction)
        #expect(activeCountAtAction == 0)
        #expect(removalsAtAction == 1)
        #expect(!monitor.isMonitoring)
        #expect(driver.activeHotKeys.isEmpty)
        #expect(!driver.isHandlerInstalled)
        #expect(driver.removeHandlerCount == 1)
        #expect(!driver.send(SuggestionHotKey.tab.id))
        #expect(!staleHandler(SuggestionHotKey.tab.id))
        #expect(!staleHandler(SuggestionHotKey.escape.id))
        #expect(actions == [.apply])

        phase = .suggesting(suggestion)
        monitor.start()
        #expect(monitor.isMonitoring)
        #expect(driver.installAttempts == 2)
        #expect(driver.activeHotKeys == [SuggestionHotKey.tab, SuggestionHotKey.escape])
        #expect(driver.send(SuggestionHotKey.escape.id))
        #expect(actions == [.apply, .dismiss])
        #expect(!monitor.isMonitoring)
        #expect(driver.activeHotKeys.isEmpty)
        #expect(driver.removeHandlerCount == 2)
    }

    @Test("Changing enabled edits reconciles Tab immediately while Esc stays scoped")
    func scopedHotKeysReconcile() {
        let suggestion = makeSuggestion()
        var phase: WatcherPhase = .suggesting(suggestion)
        var canApply = false
        var actions: [SuggestionKeyAction] = []
        let driver = FakeSuggestionHotKeyDriver()
        let monitor = SuggestionKeyMonitor(
            phaseProvider: { phase },
            canApplyProvider: { canApply },
            actionHandler: { actions.append($0) },
            driver: driver
        )

        monitor.start()
        #expect(monitor.isMonitoring)
        #expect(driver.activeHotKeys == [SuggestionHotKey.escape])
        #expect(driver.registrationAttempts.map(\.id) == [SuggestionHotKey.escape.id])
        #expect(!driver.send(SuggestionHotKey.tab.id))
        #expect(actions.isEmpty)

        canApply = true
        monitor.start()
        #expect(monitor.isMonitoring)
        #expect(driver.activeHotKeys == [SuggestionHotKey.tab, SuggestionHotKey.escape])
        #expect(driver.installAttempts == 1)
        #expect(driver.unregisteredHotKeys.isEmpty)

        canApply = false
        monitor.start()
        #expect(monitor.isMonitoring)
        #expect(driver.activeHotKeys == [SuggestionHotKey.escape])
        #expect(driver.unregisteredHotKeys == [SuggestionHotKey.tab])
        #expect(driver.removeHandlerCount == 0)
        #expect(driver.installAttempts == 1)

        phase = .idle
        monitor.start()
        #expect(!monitor.isMonitoring)
        #expect(driver.activeHotKeys.isEmpty)
        #expect(driver.unregisteredHotKeys == [SuggestionHotKey.tab, SuggestionHotKey.escape])
        #expect(driver.removeHandlerCount == 1)
        #expect(!driver.send(SuggestionHotKey.escape.id))
        #expect(actions.isEmpty)

        phase = .error(.missingAPIKey)
        monitor.start()
        #expect(monitor.isMonitoring)
        #expect(driver.activeHotKeys == [SuggestionHotKey.escape])
        #expect(driver.installAttempts == 2)
        monitor.stop()
        monitor.stop()
        #expect(!monitor.isMonitoring)
        #expect(driver.activeHotKeys.isEmpty)
        #expect(driver.removeHandlerCount == 2)
    }

    @Test("Inactive scope installs no hotkey handler or registrations")
    func inactiveScopeDoesNothing() {
        let driver = FakeSuggestionHotKeyDriver()
        let monitor = SuggestionKeyMonitor(
            phaseProvider: { .idle },
            canApplyProvider: { true },
            actionHandler: { _ in Issue.record("Inactive scope must not route keys") },
            driver: driver
        )
        monitor.start()
        #expect(!monitor.isMonitoring)
        #expect(driver.installAttempts == 0)
        #expect(driver.registrationAttempts.isEmpty)
        #expect(!driver.isHandlerInstalled)
        #expect(driver.removeHandlerCount == 0)
    }

    @Test("Unavailable hotkeys roll back and leave the card click-only until retried")
    func unavailableHotKeysRollBack() {
        let suggestion = makeSuggestion()
        var actions: [SuggestionKeyAction] = []
        let driver = FakeSuggestionHotKeyDriver()
        let monitor = SuggestionKeyMonitor(
            phaseProvider: { .suggesting(suggestion) },
            canApplyProvider: { true },
            actionHandler: { actions.append($0) },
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
        for failingID in [SuggestionHotKey.tab.id, SuggestionHotKey.escape.id] {
            let rollbackDriver = FakeSuggestionHotKeyDriver()
            rollbackDriver.failingIDs = [failingID]
            var rollbackActions: [SuggestionKeyAction] = []
            let rollbackMonitor = SuggestionKeyMonitor(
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
            #expect(
                rollbackDriver.registrationAttempts.count
                    == (failingID == SuggestionHotKey.tab.id ? 1 : 2)
            )
        }

        driver.failingIDs = []
        monitor.start()
        #expect(monitor.isMonitoring)
        #expect(driver.activeHotKeys == [SuggestionHotKey.tab, SuggestionHotKey.escape])
        #expect(driver.isHandlerInstalled)
        #expect(driver.send(SuggestionHotKey.tab.id))
        #expect(actions == [.apply])
        #expect(driver.activeHotKeys.isEmpty)
    }

    @Test("Hidden card prevents SuggestionKeyMonitor from registering hotkeys")
    func hiddenCardRegistersNoHotKeys() {
        let suggestion = makeSuggestion()
        var cardVisible = false
        let driver = FakeSuggestionHotKeyDriver()
        var actions: [SuggestionKeyAction] = []
        let monitor = SuggestionKeyMonitor(
            cardVisibleProvider: { cardVisible },
            phaseProvider: { .suggesting(suggestion) },
            canApplyProvider: { true },
            actionHandler: { actions.append($0) },
            driver: driver
        )

        monitor.start()
        #expect(!monitor.isMonitoring)
        #expect(driver.installAttempts == 0)
        #expect(driver.registrationAttempts.isEmpty)
        #expect(!driver.isHandlerInstalled)
        #expect(actions.isEmpty)

        cardVisible = true
        monitor.start()
        #expect(monitor.isMonitoring)
        #expect(driver.activeHotKeys == [SuggestionHotKey.tab, SuggestionHotKey.escape])

        cardVisible = false
        #expect(!driver.send(SuggestionHotKey.tab.id))
        #expect(!monitor.isMonitoring)
        #expect(driver.activeHotKeys.isEmpty)
        #expect(actions.isEmpty)

        cardVisible = true
        monitor.start()
        #expect(monitor.isMonitoring)
        cardVisible = false
        monitor.start()
        #expect(!monitor.isMonitoring)
        #expect(driver.activeHotKeys.isEmpty)
        #expect(actions.isEmpty)
    }

    @Test("Wave geometry stays under affected word rects with red removed and blue inserted waves")
    func waveGeometry() throws {
        let firstWord = CGRect(x: 100, y: 200, width: 64, height: 18)
        let secondWord = CGRect(x: 180, y: 200, width: 48, height: 18)
        let spans = [
            UnderlineSpan(range: NSRange(location: 0, length: 5), kind: .removed, rects: [firstWord]),
            UnderlineSpan(range: NSRange(location: 6, length: 4), kind: .inserted, rects: [secondWord]),
        ]
        let waves = UnderlineOverlayGeometry.waves(for: spans)
        #expect(waves.count == 2)
        #expect(waves[0].kind == .removed)
        #expect(waves[0].frame.minX == firstWord.minX)
        #expect(waves[0].frame.width == firstWord.width)
        #expect(waves[0].frame.maxY <= firstWord.maxY)
        #expect(waves[0].frame.minY < firstWord.maxY)
        #expect(waves[1].kind == .inserted)
        #expect(waves[1].frame.minX == secondWord.minX)
        #expect(waves[1].frame.width == secondWord.width)

        #expect(UnderlineOverlayGeometry.affectedBounds(of: spans) == firstWord.union(secondWord))
        #expect(UnderlineOverlayGeometry.affectedBounds(of: []) == nil)
        #expect(UnderlineOverlayGeometry.waves(for: []).isEmpty)

        let zeroWidthCaret = CGRect(x: 300, y: 200, width: 0, height: 18)
        let insertionSpan = UnderlineSpan(
            range: NSRange(location: 16, length: 0),
            kind: .inserted,
            rects: [zeroWidthCaret]
        )
        let insertionWave = try #require(UnderlineOverlayGeometry.waves(for: [insertionSpan]).first)
        #expect(insertionWave.frame.width >= 8)
        #expect(insertionWave.frame.midX == zeroWidthCaret.midX)

        let insertionBounds = try #require(UnderlineOverlayGeometry.affectedBounds(of: [insertionSpan]))
        #expect(insertionBounds.width == insertionWave.frame.width)
        #expect(insertionBounds.minX == insertionWave.frame.minX)
        #expect(insertionBounds.midX == zeroWidthCaret.midX)

        let insertionHit = try #require(UnderlineOverlayGeometry.hitRects(for: [insertionSpan]).first)
        #expect(insertionHit.contains(CGPoint(x: insertionWave.frame.midX, y: insertionWave.frame.midY)))
        #expect(insertionHit.contains(CGPoint(x: insertionWave.frame.midX, y: zeroWidthCaret.maxY + 8)))

        let zeroWidthRemoved = UnderlineSpan(
            range: NSRange(location: 16, length: 1),
            kind: .removed,
            rects: [zeroWidthCaret]
        )
        #expect(UnderlineOverlayGeometry.waves(for: [zeroWidthRemoved]).isEmpty)
        #expect(UnderlineOverlayGeometry.affectedBounds(of: [zeroWidthRemoved]) == nil)
        #expect(UnderlineOverlayGeometry.hitRects(for: [zeroWidthRemoved]).isEmpty)

        let removed = try #require(UnderlineOverlayGeometry.color(for: .removed).usingColorSpace(.sRGB))
        let inserted = try #require(UnderlineOverlayGeometry.color(for: .inserted).usingColorSpace(.sRGB))
        #expect(removed.redComponent > removed.blueComponent)
        #expect(inserted.blueComponent > inserted.redComponent)
    }

    @Test("Fallback indicator spans stay compact for caret and field rects")
    func fallbackIndicatorGeometry() throws {
        let zeroWidthCaret = CGRect(x: 240, y: 300, width: 0, height: 18)
        let largeField = CGRect(x: 100, y: 200, width: 600, height: 220)

        let caretSpan = try #require(
            UnderlineOverlayController.fallbackSpans(caretRect: zeroWidthCaret, fieldFrame: largeField).first
        )
        let caretBounds = try #require(UnderlineOverlayGeometry.affectedBounds(of: [caretSpan]))
        #expect(caretBounds.width == UnderlineOverlayGeometry.fallbackIndicatorWidth)
        #expect(caretBounds.midX == zeroWidthCaret.midX)
        #expect(caretBounds.minY == zeroWidthCaret.minY)
        #expect(caretBounds.height == zeroWidthCaret.height)

        let fieldSpan = try #require(
            UnderlineOverlayController.fallbackSpans(caretRect: nil, fieldFrame: largeField).first
        )
        let fieldBounds = try #require(UnderlineOverlayGeometry.affectedBounds(of: [fieldSpan]))
        #expect(fieldBounds.width == UnderlineOverlayGeometry.fallbackIndicatorWidth)
        #expect(fieldBounds.width < largeField.width)
        #expect(fieldBounds.height < largeField.height)
        #expect(largeField.contains(fieldBounds))
        let fieldHit = try #require(UnderlineOverlayGeometry.hitRects(for: [fieldSpan]).first)
        #expect(!fieldHit.contains(CGPoint(x: largeField.midX, y: largeField.midY)))

        let degenerateCaretSpan = try #require(
            UnderlineOverlayController.fallbackSpans(caretRect: .zero, fieldFrame: largeField).first
        )
        #expect(degenerateCaretSpan == fieldSpan)

        #expect(UnderlineOverlayController.fallbackSpans(caretRect: nil, fieldFrame: nil).isEmpty)
        #expect(UnderlineOverlayController.fallbackSpans(caretRect: .zero, fieldFrame: .zero).isEmpty)
    }

    @Test("Hovering affected words reveals the card once and respects leave grace")
    func hoverRevealOverlay() {
        var mouse = CGPoint(x: 10, y: 10)
        var currentTime = makeDate(2026, 12, 30, 12)
        let overlay = UnderlineOverlayController(
            presentsWindows: false,
            hoverPollInterval: 0,
            leaveGraceInterval: 0.25,
            mouseLocationProvider: { mouse },
            now: { currentTime }
        )
        let word = CGRect(x: 100, y: 200, width: 64, height: 18)
        let cardFrame = SuggestionCardLayout.positionedFrame(
            size: CGSize(width: 420, height: 120),
            anchor: word,
            visible: CGRect(x: 0, y: 0, width: 1200, height: 800)
        )
        var hoverCount = 0
        var exitCount = 0
        overlay.keepOpenRectsProvider = { [cardFrame.insetBy(dx: -8, dy: -10)] }
        overlay.onHoverExit = { exitCount += 1 }
        let spans = [UnderlineSpan(range: NSRange(location: 0, length: 5), kind: .removed, rects: [word])]

        overlay.show(spans: spans) { hoverCount += 1 }
        #expect(overlay.isVisible)
        #expect(overlay.displayedWaves.count == 1)
        #expect(overlay.affectedBounds == word)
        #expect(hoverCount == 0)
        #expect(exitCount == 0)

        mouse = CGPoint(x: word.midX, y: word.midY)
        overlay.pollHover()
        #expect(hoverCount == 1)
        overlay.pollHover()
        #expect(hoverCount == 1)

        // Move across the 8pt gap onto the card frame; hover must stay open.
        mouse = CGPoint(x: word.midX, y: word.maxY + 4)
        overlay.pollHover()
        currentTime = currentTime.addingTimeInterval(1.0)
        overlay.pollHover()
        #expect(exitCount == 0)

        mouse = CGPoint(x: cardFrame.midX, y: cardFrame.midY)
        overlay.pollHover()
        currentTime = currentTime.addingTimeInterval(1.0)
        overlay.pollHover()
        #expect(exitCount == 0)

        // Span update while card is open (toggleEdit) keeps hover active.
        overlay.show(spans: spans, preserveReveal: true) { hoverCount += 1 }
        currentTime = currentTime.addingTimeInterval(0.5)
        overlay.pollHover()
        #expect(hoverCount == 1)
        #expect(exitCount == 0)

        // Leaving both underline and card starts the 250ms grace timer.
        mouse = CGPoint(x: 900, y: 700)
        overlay.pollHover()
        currentTime = currentTime.addingTimeInterval(0.24)
        overlay.pollHover()
        #expect(exitCount == 0)

        // Re-entering before 250ms cancels the pending exit.
        mouse = CGPoint(x: word.midX, y: word.midY)
        overlay.pollHover()
        currentTime = currentTime.addingTimeInterval(1.0)
        overlay.pollHover()
        #expect(exitCount == 0)
        #expect(hoverCount == 1)

        // Staying outside >= 250ms fires onHoverExit and allows a fresh reveal.
        mouse = CGPoint(x: 900, y: 700)
        overlay.pollHover()
        currentTime = currentTime.addingTimeInterval(0.25)
        overlay.pollHover()
        #expect(exitCount == 1)

        mouse = CGPoint(x: word.midX, y: word.midY)
        overlay.pollHover()
        #expect(hoverCount == 2)

        overlay.hide()
        #expect(!overlay.isVisible)
        #expect(overlay.displayedWaves.isEmpty)

        // hide() preserves keepOpenRectsProvider and onHoverExit for the next show().
        mouse = CGPoint(x: 10, y: 10)
        overlay.show(spans: spans) { hoverCount += 1 }
        mouse = CGPoint(x: word.midX, y: word.midY)
        overlay.pollHover()
        #expect(hoverCount == 3)
        mouse = CGPoint(x: 900, y: 700)
        overlay.pollHover()
        currentTime = currentTime.addingTimeInterval(0.25)
        overlay.pollHover()
        #expect(exitCount == 2)

        overlay.show(spans: [UnderlineSpan(range: NSRange(location: 0, length: 5), kind: .removed, rects: [])])
        #expect(!overlay.isVisible)
        #expect(overlay.displayedWaves.isEmpty)
    }

    @Test("Stationary cursor at show does not pop until movement or entry from outside")
    func stationaryCursorSuppressesInitialPopup() {
        let word = CGRect(x: 100, y: 200, width: 64, height: 18)
        let spans = [UnderlineSpan(range: NSRange(location: 0, length: 5), kind: .removed, rects: [word])]
        let startPoint = CGPoint(x: word.midX, y: word.midY)
        var mouse = startPoint
        let overlay = UnderlineOverlayController(
            presentsWindows: false,
            hoverPollInterval: 0,
            mouseLocationProvider: { mouse }
        )
        var hoverCount = 0

        overlay.show(spans: spans) { hoverCount += 1 }
        overlay.pollHover()
        overlay.pollHover()
        #expect(hoverCount == 0)

        mouse = CGPoint(x: startPoint.x + 2, y: startPoint.y)
        overlay.pollHover()
        #expect(hoverCount == 1)

        // Leaving and re-entering at the exact initial point reveals immediately.
        mouse = startPoint
        overlay.show(spans: spans) { hoverCount += 1 }
        overlay.pollHover()
        #expect(hoverCount == 1)

        mouse = CGPoint(x: 500, y: 500)
        overlay.pollHover()
        #expect(hoverCount == 1)

        mouse = startPoint
        overlay.pollHover()
        #expect(hoverCount == 2)
    }

    @Test("Card positions above affected range, clamps to screen and caps long content")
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

    @Test("Hover reveal keeps the card hidden until requested, then shows above the anchor")
    func cardHoverLifecycle() throws {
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

        controller.update(
            phase: .suggesting(suggestion),
            coordinator: coordinator,
            anchor: anchor,
            revealOnHover: true
        )
        #expect(!controller.isVisible)
        #expect(controller.lastPresentation != nil)
        #expect(controller.lastFrame == nil)
        #expect(changes.isEmpty)

        controller.reveal()
        #expect(controller.isVisible)
        #expect(changes == [true])
        let frame = try #require(controller.lastFrame)
        #expect(frame.minY == anchor.maxY + SuggestionCardLayout.gap)
        #expect(frame.midX == anchor.midX)
        #expect(frame.width == 420)

        controller.reveal()
        #expect(changes == [true])

        controller.conceal()
        #expect(!controller.isVisible)
        #expect(controller.lastFrame == nil)
        #expect(controller.lastPresentation != nil)
        #expect(changes == [true, false])

        controller.conceal()
        #expect(changes == [true, false])

        controller.reveal()
        #expect(controller.isVisible)
        #expect(controller.lastFrame == frame)
        #expect(changes == [true, false, true])

        controller.update(
            phase: .suggesting(suggestion),
            coordinator: coordinator,
            anchor: anchor,
            revealOnHover: true
        )
        #expect(controller.isVisible)
        #expect(changes == [true, false, true])

        controller.update(phase: .idle, coordinator: coordinator, anchor: anchor)
        #expect(!controller.isVisible)
        #expect(changes == [true, false, true, false])

        controller.reveal()
        #expect(!controller.isVisible)
        #expect(changes == [true, false, true, false])

        controller.update(
            phase: .suggesting(suggestion),
            coordinator: coordinator,
            anchor: anchor,
            revealOnHover: false
        )
        #expect(controller.isVisible)
        #expect(changes == [true, false, true, false, true])

        controller.update(phase: .error(.missingAPIKey), coordinator: coordinator, anchor: anchor)
        #expect(controller.isVisible)
        #expect(controller.lastPresentation == nil)
        #expect(changes == [true, false, true, false, true])
    }

    @Test("Selective underline spans follow enabled preview edits")
    @MainActor
    func underlineSpansFollowEnabledPreviewEdits() async throws {
        let snapshot = FieldSnapshot(
            fieldID: "field-1",
            appBundleID: "com.example.Writer",
            text: "Lubie kawe",
            selection: NSRange(location: 10, length: 0)
        )
        let surface = FakeTextSurface(snapshot: snapshot)
        let history = try HistoryStore(path: ":memory:")
        let coordinator = SuggestionCoordinator(
            client: StubSuggestionClient { _, _, _ in
                SuggestionPayload(suggestion: "Lubię kawę", explanation: "Diakrytyki.", category: .spelling)
            },
            configProvider: { AppConfig(modelID: "google/gemma-4-26b-a4b-it") },
            apiKeyProvider: { "fixture-key-not-real" },
            surface: surface,
            history: history,
            now: { makeDate(2026, 12, 23, 12) },
            debounceNanoseconds: 1_000_000
        )
        coordinator.fieldChanged(snapshot)
        #expect(await waitUntil { coordinator.phase.suggestion != nil })

        let bounds: (NSRange) -> [CGRect] = { range in
            [
                CGRect(
                    x: CGFloat(range.location) * 7,
                    y: 0,
                    width: max(8, CGFloat(max(range.length, 1)) * 7),
                    height: 18
                )
            ]
        }
        let allSpans = SuggestionUnderlineBuilder.spans(for: coordinator.previewEdits, boundsForRange: bounds)
        #expect(allSpans.count == 2)
        #expect(allSpans.allSatisfy { $0.kind == .removed })

        coordinator.toggleEdit(id: 1)
        let remainingSpans = SuggestionUnderlineBuilder.spans(for: coordinator.previewEdits, boundsForRange: bounds)
        #expect(remainingSpans.count == 1)
        #expect(remainingSpans.first?.range == coordinator.previewEdits.first?.originalRange)

        coordinator.toggleEdit(id: 0)
        #expect(coordinator.previewEdits.isEmpty)
        #expect(SuggestionUnderlineBuilder.spans(for: coordinator.previewEdits, boundsForRange: bounds).isEmpty)

        let insertion = SelectiveEdit(
            id: 0,
            originalRange: NSRange(location: 5, length: 0),
            originalText: "",
            replacement: "!"
        )
        let insertionSpans = SuggestionUnderlineBuilder.spans(for: [insertion]) { _ in
            [CGRect(x: 40, y: 0, width: 0, height: 18)]
        }
        #expect(insertionSpans.count == 1)
        #expect(insertionSpans.first?.kind == .inserted)
        #expect(insertionSpans.first?.range == NSRange(location: 5, length: 0))

        let noBounds = SuggestionUnderlineBuilder.spans(for: [insertion]) { _ in [] }
        #expect(noBounds.isEmpty)
    }
}
