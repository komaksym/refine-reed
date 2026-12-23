import AppKit
import ReedCore
import SwiftUI

final class SuggestionCardPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
public final class SuggestionCardController {
    public var onOpenSettings: () -> Void = {}

    private var panel: SuggestionCardPanel?
    private var visualEffect: NSVisualEffectView?
    private var hostingView: NSHostingView<AnyView>?
    private var lastAnchor: CGRect?
    private var currentShowWhy = false
    private var lastSuggestionRevision: Int?
    private weak var coordinator: SuggestionCoordinator?
    public private(set) var isVisible = false
    public private(set) var lastPresentation: SuggestionCardPresentation?

    public init() {}

    public func update(phase: WatcherPhase, coordinator: SuggestionCoordinator, anchor: CGRect?) {
        self.coordinator = coordinator
        if let anchor { lastAnchor = anchor }
        switch phase {
        case .suggesting(let suggestion):
            if lastSuggestionRevision != suggestion.revision {
                lastSuggestionRevision = suggestion.revision
                currentShowWhy = false
            }
            let presentation = SuggestionCardBuilder.build(
                suggestion: suggestion,
                enabledEditIDs: coordinator.enabledEditIDs,
                showWhy: currentShowWhy
            )
            lastPresentation = presentation
            let content = SuggestionCardView(
                presentation: presentation,
                onApply: { [weak coordinator] in coordinator?.acceptSuggestion() },
                onDismiss: { [weak coordinator] in coordinator?.dismiss() },
                onToggleWhy: { [weak self, weak coordinator] in
                    guard let self, let coordinator else { return }
                    self.currentShowWhy.toggle()
                    self.update(phase: coordinator.phase, coordinator: coordinator, anchor: self.lastAnchor)
                },
                onToggleEdit: { [weak self, weak coordinator] id in
                    guard let self, let coordinator else { return }
                    coordinator.toggleEdit(id: id)
                    self.update(phase: coordinator.phase, coordinator: coordinator, anchor: self.lastAnchor)
                }
            )
            present(AnyView(content), anchor: anchor ?? lastAnchor)

        case .error(let error):
            lastSuggestionRevision = nil
            lastPresentation = nil
            let isMissingKey: Bool
            if case .missingAPIKey = error {
                isMissingKey = true
            } else {
                isMissingKey = false
            }
            let content = SuggestionErrorCardView(
                message: error.message,
                isMissingKey: isMissingKey,
                onDismiss: { [weak coordinator] in coordinator?.dismissError() },
                onRetry: { [weak coordinator] in coordinator?.retryLastCheck() },
                onOpenSettings: { [weak self] in
                    self?.onOpenSettings()
                }
            )
            currentShowWhy = false
            present(AnyView(content), anchor: anchor ?? lastAnchor)

        case .idle, .debouncing, .checking:
            lastSuggestionRevision = nil
            lastPresentation = nil
            hide()
        }
    }

    public func hide() {
        panel?.orderOut(nil)
        isVisible = false
    }

    public func toggleWhyForPreview() {
        guard let coordinator, case .suggesting = coordinator.phase else { return }
        currentShowWhy.toggle()
        update(phase: coordinator.phase, coordinator: coordinator, anchor: lastAnchor)
    }

    private func ensurePanel() -> (SuggestionCardPanel, NSVisualEffectView) {
        if let panel, let visualEffect {
            return (panel, visualEffect)
        }
        let newPanel = SuggestionCardPanel(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 120),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        newPanel.isOpaque = false
        newPanel.backgroundColor = .clear
        newPanel.hasShadow = true
        newPanel.level = .floating
        newPanel.isFloatingPanel = true
        newPanel.becomesKeyOnlyIfNeeded = true
        newPanel.hidesOnDeactivate = false
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        newPanel.appearance = NSAppearance(named: .aqua)

        let effect = NSVisualEffectView(
            frame: newPanel.contentView?.bounds ?? NSRect(x: 0, y: 0, width: 420, height: 120))
        effect.material = .popover
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.appearance = NSAppearance(named: .aqua)
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 14
        effect.layer?.masksToBounds = true
        effect.layer?.borderWidth = 1
        effect.layer?.borderColor = NSColor(white: 0.0, alpha: 0.12).cgColor
        newPanel.contentView = effect
        panel = newPanel
        visualEffect = effect
        return (newPanel, effect)
    }

    private func present(_ content: AnyView, anchor: CGRect?) {
        let (panel, effect) = ensurePanel()
        let hosting: NSHostingView<AnyView>
        if let existing = hostingView {
            hosting = existing
            hosting.rootView = content
        } else {
            hosting = NSHostingView(rootView: content)
            hosting.translatesAutoresizingMaskIntoConstraints = true
            hosting.autoresizingMask = [.width, .height]
            effect.addSubview(hosting)
            hostingView = hosting
        }

        hosting.frame = NSRect(x: 0, y: 0, width: 420, height: 10)
        hosting.layoutSubtreeIfNeeded()
        var fitting = hosting.fittingSize
        if !fitting.height.isFinite || fitting.height < 20 {
            fitting = hosting.intrinsicContentSize
        }
        let size = NSSize(width: 420, height: max(44, ceil(fitting.height.isFinite ? fitting.height : 120)))
        let frame = positionedFrame(size: size, anchor: anchor)
        panel.setFrame(frame, display: false)
        effect.frame = NSRect(origin: .zero, size: size)
        hosting.frame = NSRect(origin: .zero, size: size)
        panel.layoutIfNeeded()
        panel.orderFrontRegardless()
        isVisible = true
    }

    private func positionedFrame(size: NSSize, anchor: CGRect?) -> NSRect {
        let screen = screen(containing: anchor)
        let visible =
            screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let gap: CGFloat = 9
        var x: CGFloat
        var y: CGFloat
        if let anchor {
            x = anchor.midX - size.width / 2
            y = anchor.maxY + gap
            if y + size.height > visible.maxY - 6 {
                let below = anchor.minY - gap - size.height
                if below >= visible.minY + 6 {
                    y = below
                } else {
                    y = visible.maxY - size.height - 6
                }
            }
        } else {
            x = visible.maxX - size.width - 24
            y = visible.maxY - size.height - 24
        }
        x = min(max(x, visible.minX + 8), visible.maxX - size.width - 8)
        y = min(max(y, visible.minY + 8), visible.maxY - size.height - 8)
        return NSRect(x: round(x), y: round(y), width: size.width, height: size.height)
    }

    private func screen(containing rect: CGRect?) -> NSScreen? {
        guard let rect else { return NSScreen.main }
        let point = CGPoint(x: rect.midX, y: rect.midY)
        return NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main
    }
}
