import AppKit
import SwiftUI

/// TextKit view that draws a real wavy underline under changed diff spans.
final class WavyLayoutManager: NSLayoutManager {
    override func drawGlyphs(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        super.drawGlyphs(forGlyphRange: glyphsToShow, at: origin)
        guard let storage = textStorage,
            textContainer(forGlyphAt: glyphsToShow.location, effectiveRange: nil) != nil
        else {
            return
        }
        let fullRange = NSRange(location: 0, length: storage.length)
        storage.enumerateAttribute(.reedWavyUnderline, in: fullRange, options: []) { value, characterRange, _ in
            guard let color = value as? NSColor else { return }
            let glyphRange = self.glyphRange(forCharacterRange: characterRange, actualCharacterRange: nil)
            let visible = NSIntersectionRange(glyphRange, glyphsToShow)
            guard visible.length > 0 else { return }
            self.enumerateLineFragments(forGlyphRange: visible) { _, _, lineContainer, lineGlyphRange, _ in
                let local = NSIntersectionRange(visible, lineGlyphRange)
                guard local.length > 0 else { return }
                let bounds = self.boundingRect(forGlyphRange: local, in: lineContainer)
                let baseY = bounds.maxY + origin.y + 0.5
                let startX = bounds.minX + origin.x
                let endX = bounds.maxX + origin.x
                guard endX > startX else { return }
                let path = NSBezierPath()
                path.lineWidth = 1.35
                path.lineJoinStyle = .round
                path.lineCapStyle = .round
                path.move(to: NSPoint(x: startX, y: baseY))
                var x = startX
                var up = true
                while x < endX {
                    x = min(x + 1.6, endX)
                    path.line(to: NSPoint(x: x, y: baseY + (up ? 1.25 : -1.25)))
                    up.toggle()
                }
                color.setStroke()
                path.stroke()
            }
        }
    }
}

public final class WavyContainerView: NSView {
    let textView: NSTextView
    let wavyLayoutManager: WavyLayoutManager
    let textContainer: NSTextContainer
    private var lastAttributedText = NSAttributedString()

    public override init(frame frameRect: NSRect) {
        let storage = NSTextStorage()
        let layoutManager = WavyLayoutManager()
        let container = NSTextContainer(size: NSSize(width: max(1, frameRect.width), height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        container.widthTracksTextView = true
        storage.addLayoutManager(layoutManager)
        layoutManager.addTextContainer(container)
        let textView = NSTextView(
            frame: NSRect(x: 0, y: 0, width: max(1, frameRect.width), height: 10), textContainer: container)
        textView.drawsBackground = false
        textView.backgroundColor = .clear
        textView.isEditable = false
        textView.isSelectable = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.textContainerInset = .zero
        textView.isRichText = false
        textView.clipsToBounds = false
        self.wavyLayoutManager = layoutManager
        self.textContainer = container
        self.textView = textView
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        textView.autoresizingMask = [.width]
        addSubview(textView)
    }

    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override var isFlipped: Bool { true }

    public override func layout() {
        super.layout()
        textView.frame = NSRect(x: 0, y: 0, width: bounds.width, height: bounds.height)
        textView.textContainer?.containerSize = NSSize(width: bounds.width, height: .greatestFiniteMagnitude)
    }

    func setAttributedText(_ attributed: NSAttributedString) {
        guard !lastAttributedText.isEqual(to: attributed) else { return }
        lastAttributedText = attributed
        textView.textStorage?.setAttributedString(attributed)
        invalidateIntrinsicContentSize()
    }

    func fittingHeight(for width: CGFloat) -> CGFloat {
        guard width > 0, width.isFinite else { return 0 }
        textView.frame = NSRect(x: 0, y: 0, width: width, height: 10)
        textContainer.containerSize = NSSize(width: width, height: .greatestFiniteMagnitude)
        wavyLayoutManager.ensureLayout(for: textContainer)
        let used = wavyLayoutManager.usedRect(for: textContainer)
        return ceil(used.height) + 5
    }

    public override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
    }
}

public struct WavyDiffView: NSViewRepresentable {
    let attributedText: NSAttributedString

    public init(attributedText: NSAttributedString) {
        self.attributedText = attributedText
    }

    public func makeNSView(context: Context) -> WavyContainerView {
        let view = WavyContainerView(frame: NSRect(x: 0, y: 0, width: 360, height: 20))
        view.setAttributedText(attributedText)
        return view
    }

    public func updateNSView(_ nsView: WavyContainerView, context: Context) {
        nsView.setAttributedText(attributedText)
        nsView.invalidateIntrinsicContentSize()
    }

    public func sizeThatFits(
        _ proposal: ProposedViewSize,
        nsView: WavyContainerView,
        context: Context
    ) -> CGSize? {
        guard let width = proposal.width, width > 0, width.isFinite else { return nil }
        let height = nsView.fittingHeight(for: width)
        return CGSize(width: width, height: height)
    }
}

/// Reusable non-interactive wavy stroke used by the single-line overlay.
struct WavyStrokeShape: Shape {
    var amplitude: CGFloat = 1.3
    var wavelength: CGFloat = 6

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let midY = rect.midY
        let step: CGFloat = max(1, wavelength / 2)
        var x = rect.minX
        var up = true
        path.move(to: CGPoint(x: x, y: midY))
        while x < rect.maxX {
            x = min(x + step, rect.maxX)
            path.addLine(to: CGPoint(x: x, y: midY + (up ? amplitude : -amplitude)))
            up.toggle()
        }
        return path
    }
}
