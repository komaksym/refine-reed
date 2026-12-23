import AppKit
import ApplicationServices
import Foundation
import ReedCore

private func reedAXObserverCallback(
    _ observer: AXObserver,
    _ element: AXUIElement,
    _ notification: CFString,
    _ refcon: UnsafeMutableRawPointer?
) {
    guard let refcon else { return }
    let watcher = Unmanaged<AccessibilityWatcher>.fromOpaque(refcon).takeUnretainedValue()
    watcher.handleAXNotification(element: element, notification: notification as String)
}

/// Event-driven Accessibility watcher. It subscribes only to AX value/selection/focus notifications
/// and never installs key event taps or records keystrokes.
public final class AccessibilityWatcher {
    public var policyProvider: () -> ExclusionPolicy
    public var onFieldChanged: ((FieldSnapshot) -> Void)?
    public var onSelectionChanged: ((NSRange) -> Void)?
    public var onFocusLost: (() -> Void)?

    public private(set) var isRunning = false

    private var workspaceObserver: NSObjectProtocol?
    private var observer: AXObserver?
    private var appElement: AXUIElement?
    private var focusedElement: AXUIElement?
    private var observedPID: pid_t = 0
    private var attachedBundleID: String = ""
    private var lastValue: String?
    private var lastSelection: NSRange?
    private var lastFieldID: String?
    private var hasActiveField = false
    private let ownPID = ProcessInfo.processInfo.processIdentifier

    public init(policyProvider: @escaping () -> ExclusionPolicy = { ExclusionPolicy() }) {
        self.policyProvider = policyProvider
    }

    deinit {
        detachObserver()
        if let workspaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(workspaceObserver)
        }
    }

    public static var isAccessibilityTrusted: Bool {
        AXIsProcessTrusted()
    }

    public func start() {
        guard !isRunning else { return }
        isRunning = true
        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            self?.attach(to: app)
        }
        attach(to: NSWorkspace.shared.frontmostApplication)
    }

    public func stop() {
        guard isRunning else { return }
        isRunning = false
        if let workspaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(workspaceObserver)
            self.workspaceObserver = nil
        }
        detachObserver()
        notifyFocusLostIfNeeded()
    }

    // MARK: - Attaching

    private func attach(to app: NSRunningApplication?) {
        detachObserver()
        notifyFocusLostIfNeeded()

        guard let app else { return }
        let pid = app.processIdentifier
        guard pid != ownPID else { return }
        let bundleID = app.bundleIdentifier ?? ""
        guard !policyProvider().isAppExcluded(bundleID) else { return }
        guard AccessibilityWatcher.isAccessibilityTrusted else { return }

        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, 0.3)
        var observer: AXObserver?
        let createStatus = AXObserverCreate(pid, reedAXObserverCallback, &observer)
        guard createStatus == .success, let observer else { return }

        self.observedPID = pid
        self.attachedBundleID = bundleID
        self.appElement = appElement
        self.observer = observer

        let refcon = Unmanaged.passUnretained(self).toOpaque()
        AXObserverAddNotification(observer, appElement, kAXFocusedUIElementChangedNotification as CFString, refcon)
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        refreshFocusedElement()
    }

    private func detachObserver() {
        if let observer, let appElement {
            AXObserverRemoveNotification(observer, appElement, kAXFocusedUIElementChangedNotification as CFString)
        }
        if let observer, let focusedElement {
            AXObserverRemoveNotification(observer, focusedElement, kAXValueChangedNotification as CFString)
            AXObserverRemoveNotification(observer, focusedElement, kAXSelectedTextChangedNotification as CFString)
            AXObserverRemoveNotification(observer, focusedElement, kAXUIElementDestroyedNotification as CFString)
        }
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        observer = nil
        appElement = nil
        focusedElement = nil
        observedPID = 0
        attachedBundleID = ""
        lastValue = nil
        lastSelection = nil
        lastFieldID = nil
    }

    private func refreshFocusedElement() {
        guard isRunning, let appElement else { return }
        let newElement = copyElementAttribute(appElement, kAXFocusedUIElementAttribute)
        if let old = focusedElement, let new = newElement, CFEqual(old, new) {
            return
        }
        if let observer, let old = focusedElement {
            AXObserverRemoveNotification(observer, old, kAXValueChangedNotification as CFString)
            AXObserverRemoveNotification(observer, old, kAXSelectedTextChangedNotification as CFString)
            AXObserverRemoveNotification(observer, old, kAXUIElementDestroyedNotification as CFString)
        }
        focusedElement = newElement
        lastValue = nil
        lastSelection = nil
        lastFieldID = nil

        guard let newElement, let observer else {
            notifyFocusLostIfNeeded()
            return
        }
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        AXObserverAddNotification(observer, newElement, kAXValueChangedNotification as CFString, refcon)
        AXObserverAddNotification(observer, newElement, kAXSelectedTextChangedNotification as CFString, refcon)
        AXObserverAddNotification(observer, newElement, kAXUIElementDestroyedNotification as CFString, refcon)

        guard let snapshot = makeSnapshot(for: newElement) else {
            notifyFocusLostIfNeeded()
            return
        }
        lastValue = snapshot.text
        lastSelection = snapshot.selection
        lastFieldID = snapshot.fieldID
        hasActiveField = true
        onFieldChanged?(snapshot)
    }

    // MARK: - AX notifications

    func handleAXNotification(element: AXUIElement, notification: String) {
        guard isRunning else { return }
        if notification == (kAXFocusedUIElementChangedNotification as String) {
            refreshFocusedElement()
            return
        }
        guard let focused = focusedElement, CFEqual(focused, element) else { return }
        if notification == (kAXUIElementDestroyedNotification as String) {
            focusedElement = nil
            notifyFocusLostIfNeeded()
            return
        }
        if notification == (kAXValueChangedNotification as String) {
            valueChanged(on: element)
            return
        }
        if notification == (kAXSelectedTextChangedNotification as String) {
            selectionChanged(on: element)
        }
    }

    private func valueChanged(on element: AXUIElement) {
        guard let snapshot = makeSnapshot(for: element) else {
            notifyFocusLostIfNeeded()
            return
        }
        let previousValue = lastValue
        let previousField = lastFieldID
        if snapshot.fieldID == previousField && snapshot.text == previousValue {
            if snapshot.selection != lastSelection {
                lastSelection = snapshot.selection
            }
            return
        }
        lastValue = snapshot.text
        lastSelection = snapshot.selection
        lastFieldID = snapshot.fieldID
        hasActiveField = true
        onFieldChanged?(snapshot)
    }

    private func selectionChanged(on element: AXUIElement) {
        guard let selection = readSelection(element) else { return }
        if selection != lastSelection {
            lastSelection = selection
            onSelectionChanged?(selection)
        }
    }

    private func notifyFocusLostIfNeeded() {
        guard hasActiveField else { return }
        hasActiveField = false
        onFocusLost?()
    }

    // MARK: - Reading fields

    private func fieldMetadata(_ element: AXUIElement) -> (
        role: String?,
        subrole: String?,
        placeholder: String?,
        title: String?,
        help: String?
    ) {
        (
            stringAttribute(element, kAXRoleAttribute as String),
            stringAttribute(element, kAXSubroleAttribute as String),
            stringAttribute(element, kAXPlaceholderValueAttribute as String),
            stringAttribute(element, kAXTitleAttribute as String),
            stringAttribute(element, kAXHelpAttribute as String)
        )
    }

    private func makeSnapshot(for element: AXUIElement) -> FieldSnapshot? {
        let metadata = fieldMetadata(element)
        let policy = policyProvider()
        guard
            policy.allowsField(
                bundleID: attachedBundleID,
                role: metadata.role,
                subrole: metadata.subrole,
                placeholder: metadata.placeholder,
                title: metadata.title,
                help: metadata.help
            )
        else {
            return nil
        }
        guard let value = readTextValue(element) else { return nil }
        let length = (value as NSString).length
        var selection = readSelection(element) ?? NSRange(location: length, length: 0)
        if selection.location == NSNotFound || selection.location < 0 {
            selection = NSRange(location: length, length: 0)
        }
        let clampedLocation = min(max(0, selection.location), length)
        let clampedLength = min(max(0, selection.length), length - clampedLocation)
        selection = NSRange(location: clampedLocation, length: clampedLength)

        let fieldFrame = readFrame(element)
        let caretRect = readCaretBounds(element, selection: selection, textLength: length)
        let fieldID = "\(observedPID):\(CFHash(element))"
        return FieldSnapshot(
            fieldID: fieldID,
            appBundleID: attachedBundleID,
            text: value,
            selection: selection,
            fieldFrame: fieldFrame,
            caretRect: caretRect
        )
    }

    /// Live snapshot used right before applying a suggestion.
    public func currentFocusedSnapshot() -> FieldSnapshot? {
        guard isRunning, let focusedElement else { return nil }
        guard let app = NSRunningApplication(processIdentifier: observedPID),
            !policyProvider().isAppExcluded(app.bundleIdentifier ?? attachedBundleID)
        else {
            return nil
        }
        return makeSnapshot(for: focusedElement)
    }

    /// Replaces the focused field's text through Accessibility and restores the mapped caret.
    public func replaceFocusedText(with newText: String, selection: NSRange) -> Bool {
        guard isRunning, let element = focusedElement else { return false }
        let metadata = fieldMetadata(element)
        let policy = policyProvider()
        guard
            policy.allowsField(
                bundleID: attachedBundleID,
                role: metadata.role,
                subrole: metadata.subrole,
                placeholder: metadata.placeholder,
                title: metadata.title,
                help: metadata.help
            )
        else {
            return false
        }

        let valueStatus = AXUIElementSetAttributeValue(
            element,
            kAXValueAttribute as CFString,
            newText as CFString
        )
        if valueStatus == .success {
            return applySelection(element, selection: selection)
        }

        // Fallback for custom/web text areas that reject AXValue: replace through selected text.
        let currentText = readTextValue(element) ?? ""
        let currentLength = (currentText as NSString).length
        guard let fullRange = makeAXRange(NSRange(location: 0, length: currentLength)) else { return false }
        guard AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, fullRange) == .success
        else {
            return false
        }
        let replaceStatus = AXUIElementSetAttributeValue(
            element,
            kAXSelectedTextAttribute as CFString,
            newText as CFString
        )
        guard replaceStatus == .success else { return false }
        _ = applySelection(element, selection: selection)
        return true
    }

    private func applySelection(_ element: AXUIElement, selection: NSRange) -> Bool {
        guard let rangeValue = makeAXRange(selection) else { return false }
        return AXUIElementSetAttributeValue(
            element,
            kAXSelectedTextRangeAttribute as CFString,
            rangeValue
        ) == .success
    }

    // MARK: - AX helpers

    private func copyAttribute(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        guard status == .success else { return nil }
        return value
    }

    private func copyElementAttribute(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        guard let raw = copyAttribute(element, attribute) else { return nil }
        guard CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        return unsafeBitCast(raw, to: AXUIElement.self)
    }

    private func copyAXValueAttribute(_ element: AXUIElement, _ attribute: String) -> AXValue? {
        guard let raw = copyAttribute(element, attribute) else { return nil }
        guard CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
        return unsafeBitCast(raw, to: AXValue.self)
    }

    private func stringAttribute(_ element: AXUIElement, _ attribute: String) -> String? {
        guard let raw = copyAttribute(element, attribute) else { return nil }
        if let string = raw as? String { return string }
        if let attributed = raw as? NSAttributedString { return attributed.string }
        return nil
    }

    private func readTextValue(_ element: AXUIElement) -> String? {
        stringAttribute(element, kAXValueAttribute as String)
    }

    private func readSelection(_ element: AXUIElement) -> NSRange? {
        guard let value = copyAXValueAttribute(element, kAXSelectedTextRangeAttribute as String) else {
            return nil
        }
        var range = CFRange()
        guard AXValueGetValue(value, .cfRange, &range) else { return nil }
        return NSRange(location: range.location, length: range.length)
    }

    private func readFrame(_ element: AXUIElement) -> CGRect? {
        guard let positionValue = copyAXValueAttribute(element, kAXPositionAttribute as String),
            let sizeValue = copyAXValueAttribute(element, kAXSizeAttribute as String)
        else {
            return nil
        }
        var position = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(positionValue, .cgPoint, &position),
            AXValueGetValue(sizeValue, .cgSize, &size)
        else {
            return nil
        }
        return appKitRect(origin: position, size: size)
    }

    private func readCaretBounds(_ element: AXUIElement, selection: NSRange, textLength: Int) -> CGRect? {
        let location = min(max(0, selection.location), max(0, textLength))
        let length = min(max(0, selection.length), max(1, textLength - location))
        guard let rangeValue = makeAXRange(NSRange(location: location, length: length)) else {
            return nil
        }
        var result: CFTypeRef?
        let status = AXUIElementCopyParameterizedAttributeValue(
            element,
            kAXBoundsForRangeParameterizedAttribute as CFString,
            rangeValue,
            &result
        )
        guard status == .success, let raw = result, CFGetTypeID(raw) == AXValueGetTypeID() else {
            return nil
        }
        let axValue = unsafeBitCast(raw, to: AXValue.self)
        var rect = CGRect.zero
        guard AXValueGetValue(axValue, .cgRect, &rect) else { return nil }
        return appKitRect(origin: rect.origin, size: rect.size)
    }

    private func makeAXRange(_ range: NSRange) -> AXValue? {
        var cfRange = CFRange(location: range.location, length: range.length)
        return AXValueCreate(.cfRange, &cfRange)
    }

    private func appKitRect(origin: CGPoint, size: CGSize) -> CGRect? {
        guard size.width.isFinite, size.height.isFinite else { return nil }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        guard primaryHeight > 0 else { return nil }
        let y = primaryHeight - origin.y - size.height
        return CGRect(x: origin.x, y: y, width: size.width, height: size.height)
    }
}

@MainActor
public final class AXTextSurface: TextEditingSurface {
    private unowned let watcher: AccessibilityWatcher

    public init(watcher: AccessibilityWatcher) {
        self.watcher = watcher
    }

    public func currentSnapshot() -> FieldSnapshot? {
        watcher.currentFocusedSnapshot()
    }

    @discardableResult
    public func replaceText(with newText: String, selection: NSRange) -> Bool {
        watcher.replaceFocusedText(with: newText, selection: selection)
    }
}
