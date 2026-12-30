import AppKit

public enum UnderlineKind: Equatable, Sendable {
    case removed
    case inserted
}

public struct UnderlineSpan: Equatable, Sendable {
    public let range: NSRange
    public let kind: UnderlineKind
    public let rects: [CGRect]

    public init(range: NSRange, kind: UnderlineKind, rects: [CGRect]) {
        self.range = range
        self.kind = kind
        self.rects = rects
    }
}

public struct UnderlineWave: Equatable, Sendable {
    public let frame: CGRect
    public let kind: UnderlineKind

    public init(frame: CGRect, kind: UnderlineKind) {
        self.frame = frame
        self.kind = kind
    }
}

public enum UnderlineOverlayGeometry {
    public static let waveHeight: CGFloat = 7
    public static let minimumWaveWidth: CGFloat = 8
    public static let fallbackIndicatorWidth: CGFloat = 28
    private static let fallbackIndicatorHeight: CGFloat = 14
    private static let hitInset = NSEdgeInsets(top: 10, left: 4, bottom: 10, right: 4)

    public static func waves(for spans: [UnderlineSpan]) -> [UnderlineWave] {
        var result: [UnderlineWave] = []
        for span in spans {
            for rect in span.rects {
                guard let normalized = normalizedRect(for: rect, kind: span.kind) else { continue }
                let frame = CGRect(
                    x: normalized.minX,
                    y: normalized.minY - 3,
                    width: normalized.width,
                    height: waveHeight
                )
                result.append(UnderlineWave(frame: frame, kind: span.kind))
            }
        }
        return result
    }

    public static func affectedBounds(of spans: [UnderlineSpan]) -> CGRect? {
        var union: CGRect?
        for span in spans {
            for rect in span.rects {
                guard let normalized = normalizedRect(for: rect, kind: span.kind) else { continue }
                union = union.map { $0.union(normalized) } ?? normalized
            }
        }
        return union
    }

    public static func hitRects(for spans: [UnderlineSpan]) -> [CGRect] {
        spans.flatMap { span in
            span.rects.compactMap { rect in
                guard let base = normalizedRect(for: rect, kind: span.kind) else { return nil }
                return CGRect(
                    x: base.minX - hitInset.left,
                    y: base.minY - hitInset.bottom,
                    width: base.width + hitInset.left + hitInset.right,
                    height: base.height + hitInset.top + hitInset.bottom
                )
            }
        }
    }

    public static func color(for kind: UnderlineKind) -> NSColor {
        switch kind {
        case .removed:
            return ReedTheme.removedNS
        case .inserted:
            return ReedTheme.insertedNS
        }
    }

    private static func normalizedRect(for rect: CGRect, kind: UnderlineKind) -> CGRect? {
        guard isValid(rect), rect.height > 0 else { return nil }
        if rect.width == 0 && kind == .removed { return nil }
        let width = max(minimumWaveWidth, rect.width)
        let x = rect.width >= minimumWaveWidth ? rect.minX : rect.midX - width / 2
        return CGRect(x: x, y: rect.minY, width: width, height: rect.height)
    }

    fileprivate static func isValid(_ rect: CGRect) -> Bool {
        rect.origin.x.isFinite && rect.origin.y.isFinite
            && rect.size.width.isFinite && rect.size.height.isFinite
            && rect.width >= 0
    }

    fileprivate static func fallbackRect(caretRect: CGRect?, fieldFrame: CGRect?) -> CGRect? {
        if let caret = caretRect, isValid(caret), caret.height > 0 {
            let width = fallbackIndicatorWidth
            return CGRect(
                x: caret.midX - width / 2,
                y: caret.minY,
                width: width,
                height: caret.height
            )
        }
        if let field = fieldFrame, isValid(field), field.width > 0, field.height > 0 {
            let width = min(fallbackIndicatorWidth, field.width)
            let height = min(fallbackIndicatorHeight, field.height)
            let xInset = min(8, max(0, field.width - width))
            let yInset = min(4, max(0, field.height - height))
            return CGRect(
                x: field.minX + xInset,
                y: field.minY + yInset,
                width: width,
                height: height
            )
        }
        return nil
    }
}

final class UnderlineOverlayPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class WavyLineOverlayView: NSView {
    var strokeColor: NSColor = ReedTheme.removedNS {
        didSet { needsDisplay = true }
    }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard bounds.width > 2, bounds.height > 0 else { return }
        let path = NSBezierPath()
        path.lineWidth = ReedTheme.Stroke.wavy
        path.lineJoinStyle = .round
        path.lineCapStyle = .round
        let midY = bounds.midY
        let amplitude = min(1.5, max(0.8, bounds.height * 0.22))
        let step: CGFloat = 2.2
        var x: CGFloat = bounds.minX + 1
        var up = true
        path.move(to: NSPoint(x: x, y: midY))
        while x < bounds.maxX - 1 {
            x = min(x + step, bounds.maxX - 1)
            path.line(to: NSPoint(x: x, y: midY + (up ? amplitude : -amplitude)))
            up.toggle()
        }
        strokeColor.setStroke()
        path.stroke()
    }
}

@MainActor
public final class UnderlineOverlayController {
    private let presentsWindows: Bool
    private let hoverPollInterval: TimeInterval
    private let leaveGraceInterval: TimeInterval
    private let mouseLocationProvider: () -> CGPoint
    private let now: () -> Date
    private var panels: [UnderlineOverlayPanel] = []
    private var hoverTimer: Timer?
    private var lastSpans: [UnderlineSpan] = []
    private var hoverRects: [CGRect] = []
    private var isRevealed = false
    private var leaveDeadline: Date?
    private var suppressedInitialMouseLocation: CGPoint?
    public private(set) var isVisible = false
    public private(set) var displayedWaves: [UnderlineWave] = []
    public var keepOpenRectsProvider: (() -> [CGRect])?
    public var onHover: (() -> Void)?
    public var onHoverExit: (() -> Void)?

    public var affectedBounds: CGRect? {
        UnderlineOverlayGeometry.affectedBounds(of: lastSpans)
    }

    public static func fallbackSpans(caretRect: CGRect?, fieldFrame: CGRect?) -> [UnderlineSpan] {
        guard let rect = UnderlineOverlayGeometry.fallbackRect(caretRect: caretRect, fieldFrame: fieldFrame) else {
            return []
        }
        return [UnderlineSpan(range: NSRange(location: 0, length: 0), kind: .inserted, rects: [rect])]
    }

    public init(
        hoverPollInterval: TimeInterval = 0.05,
        leaveGraceInterval: TimeInterval = 0.25,
        mouseLocationProvider: @escaping () -> CGPoint = { NSEvent.mouseLocation },
        now: @escaping () -> Date = Date.init
    ) {
        self.presentsWindows = true
        self.hoverPollInterval = hoverPollInterval
        self.leaveGraceInterval = leaveGraceInterval
        self.mouseLocationProvider = mouseLocationProvider
        self.now = now
    }

    init(
        presentsWindows: Bool,
        hoverPollInterval: TimeInterval = 0.05,
        leaveGraceInterval: TimeInterval = 0.25,
        mouseLocationProvider: @escaping () -> CGPoint = { NSEvent.mouseLocation },
        now: @escaping () -> Date = Date.init
    ) {
        self.presentsWindows = presentsWindows
        self.hoverPollInterval = hoverPollInterval
        self.leaveGraceInterval = leaveGraceInterval
        self.mouseLocationProvider = mouseLocationProvider
        self.now = now
    }

    public func show(
        spans: [UnderlineSpan],
        preserveReveal: Bool = false,
        onHover: (() -> Void)? = nil
    ) {
        let waves = UnderlineOverlayGeometry.waves(for: spans)
        guard !waves.isEmpty else {
            hide()
            return
        }
        let wasRevealed = preserveReveal && isRevealed
        lastSpans = spans
        displayedWaves = waves
        hoverRects = UnderlineOverlayGeometry.hitRects(for: spans)
        self.onHover = onHover
        isVisible = true
        if !wasRevealed {
            isRevealed = false
            leaveDeadline = nil
            let initialPoint = mouseLocationProvider()
            suppressedInitialMouseLocation =
                hoverRects.contains(where: { $0.contains(initialPoint) }) ? initialPoint : nil
        }
        if presentsWindows {
            renderPanels(for: waves)
        }
        if hoverPollInterval > 0 {
            startHoverTimer()
        }
    }

    public func hide() {
        hoverTimer?.invalidate()
        hoverTimer = nil
        if presentsWindows {
            for panel in panels {
                panel.orderOut(nil)
            }
        }
        isVisible = false
        displayedWaves = []
        lastSpans = []
        hoverRects = []
        isRevealed = false
        leaveDeadline = nil
        suppressedInitialMouseLocation = nil
        onHover = nil
    }

    public func pollHover() {
        guard isVisible else { return }
        let point = mouseLocationProvider()
        let insideHover = hoverRects.contains { $0.contains(point) }

        if let initial = suppressedInitialMouseLocation {
            if insideHover && point == initial {
                return
            }
            suppressedInitialMouseLocation = nil
        }

        if insideHover {
            leaveDeadline = nil
            if !isRevealed {
                isRevealed = true
                onHover?()
            }
            return
        }

        guard isRevealed else { return }

        let keepOpenRects = keepOpenRectsProvider?() ?? []
        if keepOpenRects.contains(where: { $0.contains(point) }) {
            leaveDeadline = nil
            return
        }

        let timestamp = now()
        if let deadline = leaveDeadline {
            if timestamp >= deadline {
                leaveDeadline = nil
                isRevealed = false
                onHoverExit?()
            }
        } else {
            leaveDeadline = timestamp.addingTimeInterval(max(0, leaveGraceInterval))
        }
    }

    private func startHoverTimer() {
        hoverTimer?.invalidate()
        let timer = Timer(timeInterval: hoverPollInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.pollHover()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        hoverTimer = timer
    }

    private func renderPanels(for waves: [UnderlineWave]) {
        while panels.count < waves.count {
            panels.append(makePanel())
        }
        for (index, panel) in panels.enumerated() {
            guard index < waves.count else {
                panel.orderOut(nil)
                continue
            }
            let wave = waves[index]
            panel.setFrame(wave.frame, display: true)
            if let lineView = panel.contentView as? WavyLineOverlayView {
                lineView.frame = NSRect(origin: .zero, size: wave.frame.size)
                lineView.strokeColor = UnderlineOverlayGeometry.color(for: wave.kind)
                lineView.needsDisplay = true
            }
            panel.orderFrontRegardless()
        }
    }

    private func makePanel() -> UnderlineOverlayPanel {
        let panel = UnderlineOverlayPanel(
            contentRect: NSRect(x: 0, y: 0, width: 40, height: UnderlineOverlayGeometry.waveHeight),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        let lineView = WavyLineOverlayView(
            frame: NSRect(x: 0, y: 0, width: 40, height: UnderlineOverlayGeometry.waveHeight)
        )
        lineView.wantsLayer = true
        panel.contentView = lineView
        return panel
    }
}
