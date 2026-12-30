import AppKit
import Foundation
import ReedCore

@MainActor
public final class StatusBarController: NSObject, NSMenuDelegate {
    public var onOpenInsights: () -> Void = {}
    public var onOpenCoaching: () -> Void = {}
    public var onOpenSettings: () -> Void = {}
    public var onGenerateCoaching: () -> Void = {}
    public var onMenuWillOpen: () -> Void = {}
    public var statusProvider: () -> String = { "Ready · ⌃⇧Space" }
    public var needsAttentionProvider: () -> Bool = { false }

    private let statusItem: NSStatusItem
    private let menu = NSMenu()
    private let statusLine = NSMenuItem(title: "Refine Reed", action: nil, keyEquivalent: "")

    public override init() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()
        if let button = statusItem.button {
            button.image = Self.makeStatusImage()
            button.image?.isTemplate = true
            button.toolTip = "Refine Reed — press ⌃⇧Space to check"
            button.setAccessibilityLabel("Refine Reed")
        }
        menu.delegate = self
        buildMenu()
        statusItem.menu = menu
    }

    public func refresh() {
        let status = statusProvider()
        statusLine.title = "Refine Reed · \(status)"
        statusItem.button?.toolTip = "Refine Reed — \(status)"
    }

    public func menuWillOpen(_ menu: NSMenu) {
        onMenuWillOpen()
        refresh()
    }

    private func buildMenu() {
        statusLine.isEnabled = false
        menu.addItem(statusLine)
        menu.addItem(.separator())

        let insights = NSMenuItem(title: "Open Insights", action: #selector(openInsightsAction), keyEquivalent: "i")
        insights.target = self
        menu.addItem(insights)

        let coaching = NSMenuItem(title: "Weekly Coaching", action: #selector(openCoachingAction), keyEquivalent: "c")
        coaching.target = self
        menu.addItem(coaching)

        let settings = NSMenuItem(title: "Settings…", action: #selector(openSettingsAction), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)

        menu.addItem(.separator())

        let generate = NSMenuItem(
            title: "Generate Coaching Report Now", action: #selector(generateCoachingAction), keyEquivalent: "")
        generate.target = self
        menu.addItem(generate)

        menu.addItem(.separator())

        let quit = NSMenuItem(title: "Quit Refine Reed", action: #selector(quitAction), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
    }

    @objc private func openInsightsAction() {
        onOpenInsights()
    }

    @objc private func openCoachingAction() {
        onOpenCoaching()
    }

    @objc private func openSettingsAction() {
        onOpenSettings()
    }

    @objc private func generateCoachingAction() {
        onGenerateCoaching()
    }

    @objc private func quitAction() {
        NSApp.terminate(nil)
    }

    private static func makeStatusImage() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { _ in
            let color = NSColor.black
            color.setStroke()
            // Reed stem
            let stem = NSBezierPath()
            stem.move(to: NSPoint(x: 5.2, y: 2.4))
            stem.curve(
                to: NSPoint(x: 12.2, y: 15.8),
                controlPoint1: NSPoint(x: 7.4, y: 6.2),
                controlPoint2: NSPoint(x: 10.2, y: 11.2)
            )
            stem.lineWidth = 1.7
            stem.lineCapStyle = .round
            stem.stroke()

            // Left leaf
            let leftLeaf = NSBezierPath()
            leftLeaf.move(to: NSPoint(x: 8.2, y: 9.2))
            leftLeaf.curve(
                to: NSPoint(x: 2.8, y: 11.6),
                controlPoint1: NSPoint(x: 5.4, y: 10.4),
                controlPoint2: NSPoint(x: 4.0, y: 11.0)
            )
            leftLeaf.curve(
                to: NSPoint(x: 8.2, y: 9.2),
                controlPoint1: NSPoint(x: 5.8, y: 9.2),
                controlPoint2: NSPoint(x: 7.0, y: 9.0)
            )
            leftLeaf.fill()
            leftLeaf.lineWidth = 1.0
            leftLeaf.stroke()

            // Right leaf
            let rightLeaf = NSBezierPath()
            rightLeaf.move(to: NSPoint(x: 9.8, y: 11.6))
            rightLeaf.curve(
                to: NSPoint(x: 15.2, y: 11.0),
                controlPoint1: NSPoint(x: 11.8, y: 10.4),
                controlPoint2: NSPoint(x: 13.8, y: 10.4)
            )
            rightLeaf.curve(
                to: NSPoint(x: 9.8, y: 11.6),
                controlPoint1: NSPoint(x: 12.6, y: 11.8),
                controlPoint2: NSPoint(x: 11.0, y: 12.0)
            )
            rightLeaf.fill()
            rightLeaf.lineWidth = 1.0
            rightLeaf.stroke()

            // Seed head
            let head = NSBezierPath(ovalIn: NSRect(x: 10.8, y: 13.6, width: 3.8, height: 3.0))
            head.fill()
            return true
        }
        image.isTemplate = true
        return image
    }
}
