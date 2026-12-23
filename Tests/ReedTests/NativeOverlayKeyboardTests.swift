import AppKit
import Foundation
import ReedCore
import Testing

@testable import ReedKit

private final class NoopSuggestionClient: SuggestionCompleting {
    func suggest(config: AppConfig, apiKey: String, text: String) async throws -> SuggestionPayload? {
        nil
    }
}

private final class NoopSurface: TextEditingSurface {
    func currentSnapshot() -> FieldSnapshot? { nil }
    func replaceText(with newText: String, selection: NSRange) -> Bool { false }
}

private final class FakeLocalMonitor {
    var handlers: [(NSEvent) -> NSEvent?] = []
    var tokens: [NSObject] = []
    var removedTokens: [NSObject] = []
    var acceptsInstall = true

    func install(_ handler: @escaping (NSEvent) -> NSEvent?) -> Any? {
        guard acceptsInstall else { return nil }
        let token = NSObject()
        handlers.append(handler)
        tokens.append(token)
        return token
    }

    func remove(_ token: Any) {
        if let token = token as? NSObject {
            removedTokens.append(token)
        }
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

    private func keyEvent(
        _ keyCode: UInt16,
        modifiers: NSEvent.ModifierFlags = []
    ) throws -> NSEvent {
        try #require(
            NSEvent.keyEvent(
                with: .keyDown,
                location: .zero,
                modifierFlags: modifiers,
                timestamp: 0,
                windowNumber: 0,
                context: nil,
                characters: "",
                charactersIgnoringModifiers: "",
                isARepeat: false,
                keyCode: keyCode
            )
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

    @Test("Key scope stays active only while the card is visible and actionable")
    func keyScopeActivation() {
        let suggestion = makeSuggestion()
        #expect(!SuggestionKeyScope.isActive(cardVisible: false, phase: .suggesting(suggestion), canApply: true))
        #expect(SuggestionKeyScope.isActive(cardVisible: true, phase: .suggesting(suggestion), canApply: true))
        #expect(SuggestionKeyScope.isActive(cardVisible: true, phase: .suggesting(suggestion), canApply: false))
        #expect(!SuggestionKeyScope.isActive(cardVisible: false, phase: .idle, canApply: false))
        #expect(!SuggestionKeyScope.isActive(cardVisible: true, phase: .checking, canApply: true))
        #expect(SuggestionKeyScope.isActive(cardVisible: true, phase: .error(.missingAPIKey), canApply: false))
    }

    @Test("Local monitor consumes only plain navigable keys, passes the rest and stops cleanly")
    func localMonitorIsScopedAndSuppressible() throws {
        let suggestion = makeSuggestion()
        var phase: WatcherPhase = .suggesting(suggestion)
        var canApply = true
        var actions: [SuggestionKeyAction] = []
        let fake = FakeLocalMonitor()
        let monitor = SuggestionKeyMonitor(
            phaseProvider: { phase },
            canApplyProvider: { canApply },
            actionHandler: { actions.append($0) },
            installLocalMonitor: { fake.install($0) },
            removeLocalMonitor: { fake.remove($0) }
        )

        #expect(!monitor.isMonitoring)
        #expect(fake.handlers.isEmpty)

        monitor.start()
        monitor.start()
        #expect(monitor.isMonitoring)
        #expect(fake.handlers.count == 1)
        let handler = try #require(fake.handlers.first)

        let tab = try keyEvent(48)
        let escape = try keyEvent(53)
        let shiftTab = try keyEvent(48, modifiers: [.shift])
        let commandTab = try keyEvent(48, modifiers: [.command])
        let letter = try keyEvent(0)

        #expect(handler(tab) == nil)
        #expect(handler(escape) == nil)
        #expect(actions == [.apply, .dismiss])
        #expect(handler(shiftTab) === shiftTab)
        #expect(handler(commandTab) === commandTab)
        #expect(handler(letter) === letter)
        #expect(actions == [.apply, .dismiss])

        canApply = false
        let disabledTab = try keyEvent(48)
        let disabledEscape = try keyEvent(53)
        #expect(handler(disabledTab) === disabledTab)
        #expect(handler(disabledEscape) == nil)
        #expect(actions == [.apply, .dismiss, .dismiss])

        canApply = true
        phase = .idle
        #expect(handler(try keyEvent(48)) != nil)
        #expect(handler(try keyEvent(53)) != nil)
        #expect(actions == [.apply, .dismiss, .dismiss])

        monitor.stop()
        monitor.stop()
        #expect(!monitor.isMonitoring)
        #expect(fake.removedTokens.count == 1)

        var idleActions: [SuggestionKeyAction] = []
        let idleFake = FakeLocalMonitor()
        let idleMonitor = SuggestionKeyMonitor(
            phaseProvider: { .idle },
            canApplyProvider: { true },
            actionHandler: { idleActions.append($0) },
            installLocalMonitor: { idleFake.install($0) },
            removeLocalMonitor: { idleFake.remove($0) }
        )
        idleMonitor.start()
        #expect(!idleMonitor.isMonitoring)
        #expect(idleFake.handlers.isEmpty)
        #expect(idleActions.isEmpty)

        let unavailable = FakeLocalMonitor()
        unavailable.acceptsInstall = false
        let clickOnly = SuggestionKeyMonitor(
            phaseProvider: { .suggesting(suggestion) },
            canApplyProvider: { true },
            actionHandler: { _ in Issue.record("Unavailable local monitor must not consume keys") },
            installLocalMonitor: { unavailable.install($0) },
            removeLocalMonitor: { unavailable.remove($0) }
        )
        clickOnly.start()
        #expect(!clickOnly.isMonitoring)
        clickOnly.stop()
        #expect(unavailable.removedTokens.isEmpty)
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
        let insertionWave = try #require(
            UnderlineOverlayGeometry.waves(
                for: [UnderlineSpan(range: NSRange(location: 16, length: 0), kind: .inserted, rects: [zeroWidthCaret])]
            ).first
        )
        #expect(insertionWave.frame.width >= 8)
        #expect(insertionWave.frame.midX == zeroWidthCaret.midX)

        let removed = try #require(UnderlineOverlayGeometry.color(for: .removed).usingColorSpace(.sRGB))
        let inserted = try #require(UnderlineOverlayGeometry.color(for: .inserted).usingColorSpace(.sRGB))
        #expect(removed.redComponent > removed.blueComponent)
        #expect(inserted.blueComponent > inserted.redComponent)
    }

    @Test("Hovering affected words reveals the card once and resets after leaving")
    func hoverRevealOverlay() {
        var mouse = CGPoint(x: 10, y: 10)
        let overlay = UnderlineOverlayController(
            presentsWindows: false,
            hoverPollInterval: 0,
            mouseLocationProvider: { mouse }
        )
        let word = CGRect(x: 100, y: 200, width: 64, height: 18)
        var hoverCount = 0
        let spans = [UnderlineSpan(range: NSRange(location: 0, length: 5), kind: .removed, rects: [word])]

        overlay.show(spans: spans) { hoverCount += 1 }
        #expect(overlay.isVisible)
        #expect(overlay.displayedWaves.count == 1)
        #expect(overlay.affectedBounds == word)
        #expect(hoverCount == 0)

        mouse = CGPoint(x: word.midX, y: word.midY)
        overlay.pollHover()
        #expect(hoverCount == 1)
        overlay.pollHover()
        #expect(hoverCount == 1)

        mouse = CGPoint(x: 500, y: 500)
        overlay.pollHover()
        mouse = CGPoint(x: word.midX, y: word.midY)
        overlay.pollHover()
        #expect(hoverCount == 2)

        overlay.hide()
        #expect(!overlay.isVisible)
        #expect(overlay.displayedWaves.isEmpty)

        overlay.show(spans: [UnderlineSpan(range: NSRange(location: 0, length: 5), kind: .removed, rects: [])])
        #expect(!overlay.isVisible)
        #expect(overlay.displayedWaves.isEmpty)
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

        controller.update(phase: .idle, coordinator: coordinator, anchor: anchor)
        #expect(!controller.isVisible)
        #expect(changes == [true, false])

        controller.update(
            phase: .suggesting(suggestion),
            coordinator: coordinator,
            anchor: anchor,
            revealOnHover: false
        )
        #expect(controller.isVisible)
        #expect(changes == [true, false, true])

        controller.update(phase: .error(.missingAPIKey), coordinator: coordinator, anchor: anchor)
        #expect(controller.isVisible)
        #expect(controller.lastPresentation == nil)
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
