import AppKit
import SwiftUI

final class UnderlineOverlayPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class WavyLineOverlayView: NSView {
    var strokeColor: NSColor = .systemTeal {
        didSet { needsDisplay = true }
    }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard bounds.width > 2 else { return }
        let path = NSBezierPath()
        path.lineWidth = 1.6
        path.lineJoinStyle = .round
        path.lineCapStyle = .round
        let midY = bounds.midY
        let amplitude: CGFloat = 1.6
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
    private let panel: UnderlineOverlayPanel
    private let lineView: WavyLineOverlayView
    public private(set) var isVisible = false

    public init() {
        panel = UnderlineOverlayPanel(
            contentRect: NSRect(x: 0, y: 0, width: 240, height: 9),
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
        lineView = WavyLineOverlayView(frame: NSRect(x: 0, y: 0, width: 240, height: 9))
        lineView.wantsLayer = true
        panel.contentView = lineView
    }

    public func show(under fieldFrame: CGRect, color: NSColor? = nil) {
        guard fieldFrame.width > 24, fieldFrame.height > 8 else {
            hide()
            return
        }
        let width = max(28, min(fieldFrame.width - 10, 560))
        let rect = NSRect(x: fieldFrame.minX + 5, y: fieldFrame.minY - 1, width: width, height: 9)
        panel.setFrame(rect, display: true)
        lineView.frame = NSRect(origin: .zero, size: rect.size)
        if let color {
            lineView.strokeColor = color
        } else {
            lineView.strokeColor = NSColor(calibratedRed: 0.12, green: 0.48, blue: 0.40, alpha: 0.95)
        }
        panel.orderFrontRegardless()
        isVisible = true
    }

    public func hide() {
        panel.orderOut(nil)
        isVisible = false
    }
}
