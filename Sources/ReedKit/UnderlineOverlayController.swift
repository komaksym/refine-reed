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
    private static let hitInset = NSEdgeInsets(top: 6, left: 4, bottom: 6, right: 4)

    public static func waves(for spans: [UnderlineSpan]) -> [UnderlineWave] {
        var result: [UnderlineWave] = []
        for span in spans {
            for rect in span.rects where isValid(rect) && rect.height > 0 {
                if rect.width == 0 && span.kind == .removed { continue }
                let width = max(minimumWaveWidth, rect.width)
                let x = rect.width >= minimumWaveWidth ? rect.minX : rect.midX - width / 2
                let frame = CGRect(
                    x: x,
                    y: rect.minY - 3,
                    width: width,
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
            for rect in span.rects where isValid(rect) && rect.width > 0 && rect.height > 0 {
                union = union.map { $0.union(rect) } ?? rect
            }
        }
        return union
    }

    public static func hitRects(for spans: [UnderlineSpan]) -> [CGRect] {
        spans.flatMap { span in
            span.rects.compactMap { rect in
                guard isValid(rect), rect.height > 0 else { return nil }
                let width = max(minimumWaveWidth, rect.width)
                let x = rect.width >= minimumWaveWidth ? rect.minX : rect.midX - width / 2
                let base = CGRect(x: x, y: rect.minY, width: width, height: rect.height)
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
            return NSColor(srgbRed: 0.12, green: 0.43, blue: 0.82, alpha: 0.95)
        }
    }

    private static func isValid(_ rect: CGRect) -> Bool {
        rect.origin.x.isFinite && rect.origin.y.isFinite
            && rect.size.width.isFinite && rect.size.height.isFinite
            && rect.width >= 0
    }
}

final class UnderlineOverlayPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class WavyLineOverlayView: NSView {
    var strokeColor: NSColor = .systemRed {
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
    private let mouseLocationProvider: () -> CGPoint
    private var panels: [UnderlineOverlayPanel] = []
    private var hoverTimer: Timer?
    private var lastSpans: [UnderlineSpan] = []
    private var hoverRects: [CGRect] = []
    private var hasEnteredHover = false
    public private(set) var isVisible = false
    public private(set) var displayedWaves: [UnderlineWave] = []
    public var onHover: (() -> Void)?

    public var affectedBounds: CGRect? {
        UnderlineOverlayGeometry.affectedBounds(of: lastSpans)
    }

    public init(
        hoverPollInterval: TimeInterval = 0.05,
        mouseLocationProvider: @escaping () -> CGPoint = { NSEvent.mouseLocation }
    ) {
        self.presentsWindows = true
        self.hoverPollInterval = hoverPollInterval
        self.mouseLocationProvider = mouseLocationProvider
    }

    init(
        presentsWindows: Bool,
        hoverPollInterval: TimeInterval = 0.05,
        mouseLocationProvider: @escaping () -> CGPoint = { NSEvent.mouseLocation }
    ) {
        self.presentsWindows = presentsWindows
        self.hoverPollInterval = hoverPollInterval
        self.mouseLocationProvider = mouseLocationProvider
    }

    public func show(spans: [UnderlineSpan], onHover: (() -> Void)? = nil) {
        let waves = UnderlineOverlayGeometry.waves(for: spans)
        guard !waves.isEmpty else {
            hide()
            return
        }
        lastSpans = spans
        displayedWaves = waves
        hoverRects = UnderlineOverlayGeometry.hitRects(for: spans)
        self.onHover = onHover
        hasEnteredHover = false
        isVisible = true
        if presentsWindows {
            renderPanels(for: waves)
        }
        if hoverPollInterval > 0 {
            startHoverTimer()
        }
        pollHover()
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
        hasEnteredHover = false
        onHover = nil
    }

    public func pollHover() {
        guard isVisible else { return }
        let point = mouseLocationProvider()
        let inside = hoverRects.contains { $0.contains(point) }
        if inside {
            if !hasEnteredHover {
                hasEnteredHover = true
                onHover?()
            }
        } else {
            hasEnteredHover = false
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
