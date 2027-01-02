import AppKit
import ReedCore
import SwiftUI

final class SuggestionCardPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

final class SuggestionCardEffectView: NSVisualEffectView {
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateBorderColor()
    }

    func updateBorderColor() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.borderColor = ReedTheme.borderNS.cgColor
        }
    }
}

public enum SuggestionCardLayout {
    public static let preferredWidth: CGFloat = 420
    public static let compactWidth: CGFloat = 240
    public static let gap: CGFloat = 8
    public static let margin: CGFloat = 8
    public static let maxCardHeight: CGFloat = 460
    public static let maxDiffHeight: CGFloat = 200
    public static let maxChipsHeight: CGFloat = 80
    public static let minDiffHeight: CGFloat = 80
    public static let minChipsHeight: CGFloat = 44
    public static let maxExplanationHeight: CGFloat = 88

    public struct Caps: Equatable {
        public let diffHeight: CGFloat?
        public let chipsHeight: CGFloat?
        public let explanationHeight: CGFloat?

        public init(
            diffHeight: CGFloat? = nil,
            chipsHeight: CGFloat? = nil,
            explanationHeight: CGFloat? = nil
        ) {
            self.diffHeight = diffHeight
            self.chipsHeight = chipsHeight
            self.explanationHeight = explanationHeight
        }

        public static let defaults = Caps()

        public func tighteningChips() -> Caps {
            Caps(
                diffHeight: diffHeight,
                chipsHeight: SuggestionCardLayout.minChipsHeight,
                explanationHeight: explanationHeight
            )
        }

        public func tighteningDiff() -> Caps {
            Caps(
                diffHeight: SuggestionCardLayout.minDiffHeight,
                chipsHeight: chipsHeight,
                explanationHeight: explanationHeight
            )
        }
    }

    public static func overflowCaps(
        naturalHeight: CGFloat,
        maxHeight: CGFloat,
        explanationVisible: Bool
    ) -> Caps {
        let excess = max(0, ceil(naturalHeight) - maxHeight)
        return Caps(
            diffHeight: max(minDiffHeight, maxDiffHeight - excess),
            chipsHeight: maxChipsHeight,
            explanationHeight: explanationVisible ? maxExplanationHeight : nil
        )
    }

    static func explanationHeight(for text: String, availableWidth: CGFloat) -> CGFloat {
        let bullets = SuggestionCardBuilder.bullets(from: text)
        guard !bullets.isEmpty else { return 0 }
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = ReedTheme.Spacing.line
        let attributes: [NSAttributedString.Key: Any] = [
            .font: ReedTheme.NSFonts.body,
            .paragraphStyle: paragraph,
        ]
        let textWidth = max(1, availableWidth - ReedTheme.Size.iconColumn - ReedTheme.Spacing.sm)
        var total: CGFloat = 0
        for bullet in bullets {
            let rect = (bullet as NSString).boundingRect(
                with: CGSize(width: textWidth, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: attributes
            )
            total += ceil(rect.height)
        }
        return total + CGFloat(max(0, bullets.count - 1)) * ReedTheme.Spacing.sm
    }

    public static func fittedSize(
        preferredWidth: CGFloat,
        naturalHeight: CGFloat,
        visible: CGRect
    ) -> CGSize {
        let availableWidth = max(240, visible.width - 2 * margin)
        let width = min(preferredWidth, availableWidth)
        let maxHeight = min(maxCardHeight, max(120, visible.height - 2 * margin))
        let sanitized = naturalHeight.isFinite ? naturalHeight : 120
        let height = min(max(44, ceil(sanitized)), maxHeight)
        return CGSize(width: width, height: height)
    }

    static func chipFlowHeight(labels: [String], availableWidth: CGFloat) -> CGFloat {
        guard !labels.isEmpty else { return 0 }
        let spacing = ReedTheme.Spacing.sm
        let rowHeight = ReedTheme.Size.controlHeight
        let font = NSFont.systemFont(ofSize: 13, weight: .medium)
        var x: CGFloat = 0
        var rows = 1
        for label in labels {
            let textWidth = ceil((label as NSString).size(withAttributes: [.font: font]).width)
            let chipWidth = textWidth + 48
            if x > 0 && x + chipWidth > availableWidth {
                rows += 1
                x = 0
            }
            x += chipWidth + spacing
        }
        return CGFloat(rows) * rowHeight + CGFloat(max(0, rows - 1)) * spacing
    }

    public static func positionedFrame(size: CGSize, anchor: CGRect?, visible: CGRect) -> CGRect {
        let x: CGFloat
        var y: CGFloat
        if let anchor {
            x = anchor.midX - size.width / 2
            y = anchor.maxY + gap
            if y + size.height > visible.maxY - margin {
                let below = anchor.minY - gap - size.height
                if below >= visible.minY + margin {
                    y = below
                } else {
                    y = visible.maxY - size.height - margin
                }
            }
        } else {
            x = visible.maxX - size.width - 24
            y = visible.maxY - size.height - 24
        }
        let minX = visible.minX + margin
        let maxX = max(minX, visible.maxX - size.width - margin)
        let minY = visible.minY + margin
        let maxY = max(minY, visible.maxY - size.height - margin)
        let clampedX = min(max(x, minX), maxX)
        let clampedY = min(max(y, minY), maxY)
        return NSRect(x: round(clampedX), y: round(clampedY), width: size.width, height: size.height)
    }
}

@MainActor
public final class SuggestionCardController {
    public var onOpenSettings: () -> Void = {}
    public var onVisibilityChange: ((Bool) -> Void)?
    public private(set) var isVisible = false
    public private(set) var lastPresentation: SuggestionCardPresentation?
    public private(set) var lastFrame: CGRect?

    private let presentsWindows: Bool
    private let visibleFrameProvider: (() -> CGRect?)?
    private var panel: SuggestionCardPanel?
    private var visualEffect: SuggestionCardEffectView?
    private var hostingView: NSHostingView<AnyView>?
    private var lastAnchor: CGRect?
    private var currentShowWhy = false
    private var lastSuggestionRevision: Int?
    private weak var coordinator: SuggestionCoordinator?

    public init() {
        presentsWindows = true
        visibleFrameProvider = nil
    }

    init(presentsWindows: Bool, visibleFrameProvider: (() -> CGRect?)? = nil) {
        self.presentsWindows = presentsWindows
        self.visibleFrameProvider = visibleFrameProvider
    }

    public func update(
        phase: WatcherPhase,
        coordinator: SuggestionCoordinator,
        anchor: CGRect?
    ) {
        self.coordinator = coordinator
        if let anchor { lastAnchor = anchor }
        switch phase {
        case .notice(let reason):
            lastSuggestionRevision = nil
            lastPresentation = nil
            currentShowWhy = false
            let builder: (CGFloat, SuggestionCardLayout.Caps) -> AnyView = { width, _ in
                AnyView(SuggestionNoticeCardView(message: reason.noticeMessage, cardWidth: width))
            }
            present(preferredWidth: SuggestionCardLayout.compactWidth, builder)

        case .checking:
            lastSuggestionRevision = nil
            lastPresentation = nil
            currentShowWhy = false
            let builder: (CGFloat, SuggestionCardLayout.Caps) -> AnyView = { width, _ in
                AnyView(SuggestionPendingCardView(cardWidth: width))
            }
            present(preferredWidth: SuggestionCardLayout.compactWidth, builder)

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
            present(
                preferredWidth: SuggestionCardLayout.preferredWidth,
                explanationVisible: presentation.explanationVisible,
                makeSuggestionContentBuilder(presentation: presentation, coordinator: coordinator)
            )

        case .clean:
            lastSuggestionRevision = nil
            lastPresentation = nil
            currentShowWhy = false
            let builder: (CGFloat, SuggestionCardLayout.Caps) -> AnyView = { width, _ in
                AnyView(SuggestionCleanCardView(cardWidth: width))
            }
            present(preferredWidth: SuggestionCardLayout.compactWidth, builder)

        case .error(let error):
            lastSuggestionRevision = nil
            lastPresentation = nil
            let isMissingKey: Bool
            if case .missingAPIKey = error {
                isMissingKey = true
            } else {
                isMissingKey = false
            }
            let title = SuggestionErrorCardView.title(for: error)
            let builder: (CGFloat, SuggestionCardLayout.Caps) -> AnyView = { [weak self, weak coordinator] width, _ in
                let content = SuggestionErrorCardView(
                    title: title,
                    message: error.message,
                    isMissingKey: isMissingKey,
                    cardWidth: width,
                    onDismiss: { [weak coordinator] in coordinator?.dismissError() },
                    onRetry: { [weak coordinator] in coordinator?.retryLastCheck() },
                    onOpenSettings: { [weak self] in
                        self?.onOpenSettings()
                    }
                )
                return AnyView(content)
            }
            currentShowWhy = false
            present(preferredWidth: SuggestionCardLayout.preferredWidth, builder)

        case .idle:
            lastSuggestionRevision = nil
            lastPresentation = nil
            hide()
        }
    }

    public func hide() {
        if presentsWindows {
            panel?.orderOut(nil)
        }
        lastAnchor = nil
        let wasVisible = isVisible
        isVisible = false
        lastFrame = nil
        if wasVisible {
            onVisibilityChange?(false)
        }
    }

    public func toggleWhyForPreview() {
        guard let coordinator, case .suggesting = coordinator.phase else { return }
        currentShowWhy.toggle()
        update(phase: coordinator.phase, coordinator: coordinator, anchor: lastAnchor)
    }

    private func makeSuggestionContentBuilder(
        presentation: SuggestionCardPresentation,
        coordinator: SuggestionCoordinator
    ) -> (CGFloat, SuggestionCardLayout.Caps) -> AnyView {
        { width, caps in
            let content = SuggestionCardView(
                presentation: presentation,
                cardWidth: width,
                maxDiffHeight: caps.diffHeight,
                maxChipsHeight: caps.chipsHeight,
                maxExplanationHeight: caps.explanationHeight,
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
            return AnyView(content)
        }
    }

    private func ensurePanel() -> (SuggestionCardPanel, SuggestionCardEffectView) {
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

        let effect = SuggestionCardEffectView(
            frame: newPanel.contentView?.bounds ?? NSRect(x: 0, y: 0, width: 420, height: 120))
        effect.material = .popover
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = ReedTheme.Radius.panel
        effect.layer?.cornerCurve = .continuous
        effect.layer?.masksToBounds = true
        effect.layer?.borderWidth = ReedTheme.Stroke.ui
        effect.updateBorderColor()
        newPanel.contentView = effect
        panel = newPanel
        visualEffect = effect
        return (newPanel, effect)
    }

    private func ensureHosting(in effect: SuggestionCardEffectView) -> NSHostingView<AnyView> {
        if let hostingView { return hostingView }
        let hosting = NSHostingView(rootView: AnyView(EmptyView()))
        hosting.translatesAutoresizingMaskIntoConstraints = true
        hosting.autoresizingMask = [.width, .height]
        effect.addSubview(hosting)
        hostingView = hosting
        return hosting
    }

    private func present(
        preferredWidth: CGFloat = SuggestionCardLayout.preferredWidth,
        explanationVisible: Bool = false,
        _ builder: @escaping (CGFloat, SuggestionCardLayout.Caps) -> AnyView
    ) {
        let visible = visibleFrame(containing: lastAnchor)
        let width = SuggestionCardLayout.fittedSize(
            preferredWidth: preferredWidth,
            naturalHeight: 120,
            visible: visible
        ).width
        guard presentsWindows else {
            let size = SuggestionCardLayout.fittedSize(
                preferredWidth: width,
                naturalHeight: 120,
                visible: visible
            )
            let wasVisible = isVisible
            lastFrame = SuggestionCardLayout.positionedFrame(size: size, anchor: lastAnchor, visible: visible)
            isVisible = true
            if !wasVisible {
                onVisibilityChange?(true)
            }
            return
        }

        let (panel, effect) = ensurePanel()
        let hosting = ensureHosting(in: effect)
        let maxHeight = min(
            SuggestionCardLayout.maxCardHeight,
            max(160, visible.height - 2 * SuggestionCardLayout.margin)
        )
        let measured = SuggestionCardMeasurer.bounded(
            width: width,
            maxHeight: maxHeight,
            explanationVisible: explanationVisible,
            hosting: hosting,
            builder: builder
        )
        let size = SuggestionCardLayout.fittedSize(
            preferredWidth: width,
            naturalHeight: measured.height,
            visible: visible
        )
        let frame = SuggestionCardLayout.positionedFrame(size: size, anchor: lastAnchor, visible: visible)
        panel.setFrame(frame, display: true)
        effect.frame = NSRect(origin: .zero, size: size)
        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.rootView = builder(width, measured.caps)
        effect.needsDisplay = true
        hosting.needsDisplay = true
        hosting.needsLayout = true
        let wasVisible = isVisible
        hosting.layoutSubtreeIfNeeded()
        panel.layoutIfNeeded()
        hosting.display()
        panel.displayIfNeeded()
        panel.orderFrontRegardless()
        lastFrame = frame
        isVisible = true
        if !wasVisible {
            onVisibilityChange?(true)
        }
    }

    private func visibleFrame(containing rect: CGRect?) -> CGRect {
        if let visibleFrameProvider, let provided = visibleFrameProvider() {
            return provided
        }
        if let rect {
            let point = CGPoint(x: rect.midX, y: rect.midY)
            if let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) {
                return screen.visibleFrame
            }
        }
        if let main = NSScreen.main {
            return main.visibleFrame
        }
        return NSRect(x: 0, y: 0, width: 1440, height: 900)
    }
}

@MainActor
enum SuggestionCardMeasurer {
    static func measure(
        width: CGFloat,
        hosting: NSHostingView<AnyView>,
        caps: SuggestionCardLayout.Caps,
        builder: (CGFloat, SuggestionCardLayout.Caps) -> AnyView
    ) -> CGFloat {
        // Propose a generous height so SwiftUI measures the intrinsic card height
        // instead of compressing the root view into the old window height.
        hosting.frame = NSRect(x: 0, y: 0, width: width, height: 2_000)
        hosting.rootView = builder(width, caps)
        hosting.needsLayout = true
        hosting.layoutSubtreeIfNeeded()
        var height = hosting.fittingSize.height
        if !height.isFinite || height < 20 {
            height = hosting.intrinsicContentSize.height
        }
        if !height.isFinite || height < 20 {
            height = 120
        }
        return height
    }

    static func bounded(
        width: CGFloat,
        maxHeight: CGFloat,
        explanationVisible: Bool,
        hosting: NSHostingView<AnyView>,
        builder: (CGFloat, SuggestionCardLayout.Caps) -> AnyView
    ) -> (height: CGFloat, caps: SuggestionCardLayout.Caps) {
        let initial = measure(width: width, hosting: hosting, caps: .defaults, builder: builder)
        guard ceil(initial) > maxHeight else { return (initial, .defaults) }
        var caps = SuggestionCardLayout.overflowCaps(
            naturalHeight: initial,
            maxHeight: maxHeight,
            explanationVisible: explanationVisible
        )
        var height = measure(width: width, hosting: hosting, caps: caps, builder: builder)
        if ceil(height) > maxHeight {
            caps = caps.tighteningChips()
            height = measure(width: width, hosting: hosting, caps: caps, builder: builder)
        }
        if ceil(height) > maxHeight {
            caps = caps.tighteningDiff()
            height = measure(width: width, hosting: hosting, caps: caps, builder: builder)
        }
        return (height, caps)
    }
}
