import AppKit
import SwiftUI

@MainActor
public final class ReedWindowController: NSWindowController, NSWindowDelegate {
    private let model: AppModel

    public init(model: AppModel) {
        self.model = model
        let contentRect = NSRect(x: 0, y: 0, width: 800, height: 735)
        let window = NSWindow(
            contentRect: contentRect,
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Refine Reed"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 760, height: 620)
        window.setAccessibilityTitle("Refine Reed")
        let hosting = NSHostingView(rootView: AppShellView(model: model))
        hosting.frame = NSRect(origin: .zero, size: contentRect.size)
        hosting.autoresizingMask = [.width, .height]
        window.contentView = hosting
        let restored = window.setFrameAutosaveName("RefineReedMainWindow")
        if !restored {
            window.center()
        }
        super.init(window: window)
        window.delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func show(section: AppSection) {
        model.openSection(section)
        presentWindow()
    }

    func showInitial(section: AppSection) {
        model.resetNavigation(to: section)
        presentWindow()
    }

    private func presentWindow() {
        guard let window else { return }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    public func windowWillClose(_ notification: Notification) {
        model.clearAPIKeyDraft()
    }
}
