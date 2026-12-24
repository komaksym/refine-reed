import AppKit
import Foundation
import ReedKit

@MainActor
final class ReedPasteProbeDelegate: NSObject, NSApplicationDelegate {
    private let outputPath: String
    private var window: NSWindow?
    private var field: NSSecureTextField?
    private var didRun = false

    init(outputPath: String) {
        self.outputPath = outputPath
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        ReedMainMenu.install(on: NSApp, settingsTarget: self)

        let contentRect = NSRect(x: 0, y: 0, width: 460, height: 140)
        let window = NSWindow(
            contentRect: contentRect,
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "Refine Reed Paste Probe"
        window.isReleasedWhenClosed = false
        window.setAccessibilityTitle("Refine Reed Paste Probe")

        let content = NSView(frame: contentRect)
        let field = NSSecureTextField(frame: NSRect(x: 24, y: 56, width: 412, height: 28))
        field.placeholderString = "Paste a new key"
        field.isEditable = true
        field.isSelectable = true
        field.stringValue = ""
        content.addSubview(field)
        window.contentView = content

        self.window = window
        self.field = field
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        _ = window.makeFirstResponder(field)
        field.selectText(nil)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.runProbe()
        }
    }

    @objc func showSettings(_ sender: Any?) {}

    private func runProbe() {
        guard !didRun else { return }
        didRun = true
        guard let window, let field else {
            finish(["passed": false, "error": "probe window or field missing"])
            return
        }

        let expected = ProcessInfo.processInfo.environment["REED_PASTE_PROBE_EXPECTED"] ?? ""
        let menus = NSApp.mainMenu?.items.compactMap(\.submenu) ?? []
        let menuTitles = menus.map(\.title)
        let editMenu = menus.first { $0.title == "Edit" }
        let pasteItem = editMenu?.items.first { $0.action == ReedMainMenu.pasteAction }

        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        _ = window.makeFirstResponder(field)
        field.selectText(nil)

        var dispatched = false
        if let pasteItem, let action = pasteItem.action {
            dispatched = NSApp.sendAction(action, to: pasteItem.target, from: pasteItem)
        }

        let editorText = (field.currentEditor() as? NSTextView)?.string ?? ""
        let fieldText = field.stringValue
        let pastedText = editorText.isEmpty ? fieldText : editorText
        let itemPresent = pasteItem != nil
        let keyOK = pasteItem?.keyEquivalent == "v"
        let modifiers = pasteItem?.keyEquivalentModifierMask ?? []
        let commandOK = modifiers.contains(.command)
        let optionOK = modifiers.contains(.option)
        let shiftOK = modifiers.contains(.shift)
        let targetOK = pasteItem?.target == nil
        let titleOK = pasteItem?.title == "Paste"
        let passed =
            itemPresent && keyOK && commandOK && targetOK && titleOK && dispatched && !expected.isEmpty
            && pastedText == expected
        let actionName: String
        if let action = pasteItem?.action {
            actionName = NSStringFromSelector(action)
        } else {
            actionName = ""
        }
        let firstResponder = window.firstResponder.map { String(describing: type(of: $0)) } ?? ""

        let payload: [String: Any] = [
            "passed": passed,
            "expected_length": expected.count,
            "pasted_length": pastedText.count,
            "pasted_text": pastedText,
            "menu_titles": menuTitles,
            "paste_item_present": itemPresent,
            "paste_title": pasteItem?.title ?? "",
            "paste_action": actionName,
            "paste_key_equivalent": pasteItem?.keyEquivalent ?? "",
            "paste_modifiers_include_command": commandOK,
            "paste_modifiers_include_option": optionOK,
            "paste_modifiers_include_shift": shiftOK,
            "paste_target_is_first_responder": targetOK,
            "paste_action_dispatched": dispatched,
            "secure_field_class": String(describing: type(of: field)),
            "window_is_key": window.isKeyWindow,
            "app_is_active": NSApp.isActive,
            "activation_policy_is_regular": NSApp.activationPolicy() == .regular,
            "first_responder": firstResponder,
        ]
        finish(payload, passed: passed)
    }

    private func finish(_ payload: [String: Any], passed: Bool = false) {
        let url = URL(fileURLWithPath: outputPath)
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let data = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: url, options: .atomic)
        } catch {
            FileHandle.standardError.write(Data("paste probe write failed: \(error.localizedDescription)\n".utf8))
        }
        exit(passed ? 0 : 1)
    }
}
