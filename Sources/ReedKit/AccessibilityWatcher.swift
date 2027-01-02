import AppKit
import ApplicationServices
import Foundation
import ReedCore

struct AXAppIdentity: Equatable {
    let pid: pid_t
    let bundleID: String?
}

struct AXFieldMetadata: Equatable {
    let role: String?
    let subrole: String?
    let placeholder: String?
    let title: String?
    let help: String?
    let description: String?
}

protocol AXElementToken: AnyObject {
    func isSameElement(as other: any AXElementToken) -> Bool
    var elementHash: Int { get }
}

protocol AXWorkspaceBridge: AnyObject {
    var isAccessibilityTrusted: Bool { get }
    func frontmostApplication() -> AXAppIdentity?
    func observeActivation(_ handler: @escaping (AXAppIdentity?) -> Void)
    func stopObservingActivation()
    func observeTermination(_ handler: @escaping (pid_t) -> Void)
    func stopObservingTermination()
}

extension AXWorkspaceBridge {
    func observeTermination(_ handler: @escaping (pid_t) -> Void) {}
    func stopObservingTermination() {}
}

enum AXFocusReadResult {
    case focused(any AXElementToken)
    case empty
    case cannotComplete
}

enum AXManualAccessibilityProbeResult: Equatable {
    case enabled
    case disabled
    case cannotComplete
    case unsupported
}

enum AXManualAccessibilityEnableResult: Equatable {
    case succeeded
    case cannotComplete
    case failed
}

protocol AXBridge: AnyObject {
    var settlePollInterval: TimeInterval { get }
    var settleMaxAttempts: Int { get }
    var pasteSettleMaxAttempts: Int { get }
    func focusedElement(pid: pid_t) -> (any AXElementToken)?
    func retryFocusedElement(pid: pid_t) -> AXFocusReadResult
    func manualAccessibilityState(pid: pid_t) -> AXManualAccessibilityProbeResult
    func enableManualAccessibility(pid: pid_t) -> AXManualAccessibilityEnableResult
    func metadata(of element: any AXElementToken) -> AXFieldMetadata
    func readValue(of element: any AXElementToken) -> String?
    func readSelection(of element: any AXElementToken) -> NSRange?
    func readSelectedText(of element: any AXElementToken) -> String?
    func readFrame(of element: any AXElementToken) -> CGRect?
    func boundsForRange(_ range: NSRange, of element: any AXElementToken) -> CGRect?
    func setValue(_ value: String, on element: any AXElementToken) -> Bool
    func setSelectedRange(_ range: NSRange, on element: any AXElementToken) -> Bool
    func setSelectedText(_ text: String, on element: any AXElementToken) -> Bool
    func performPasteMenuAction(for pid: pid_t) -> Bool
    func performDeleteMenuAction(for pid: pid_t) -> Bool
}

extension AXBridge {
    var settlePollInterval: TimeInterval { 0 }
    var settleMaxAttempts: Int { 1 }
    var pasteSettleMaxAttempts: Int { 1 }
    func retryFocusedElement(pid: pid_t) -> AXFocusReadResult {
        guard let element = focusedElement(pid: pid) else { return .empty }
        return .focused(element)
    }
    func manualAccessibilityState(pid: pid_t) -> AXManualAccessibilityProbeResult { .unsupported }
    func enableManualAccessibility(pid: pid_t) -> AXManualAccessibilityEnableResult { .failed }
    func readSelectedText(of element: any AXElementToken) -> String? { nil }
    func performPasteMenuAction(for pid: pid_t) -> Bool { false }
    func performDeleteMenuAction(for pid: pid_t) -> Bool { false }
}

protocol AXObservationBridge: AnyObject {
    var onFocusChanged: (() -> Void)? { get set }
    var onElementNotification: ((any AXElementToken, String) -> Void)? { get set }
    func attach(pid: pid_t) -> Bool
    func detach()
    func observe(element: any AXElementToken)
    func unobserve(element: any AXElementToken)
}

private func reedAXObserverCallback(
    _ observer: AXObserver,
    _ element: AXUIElement,
    _ notification: CFString,
    _ refcon: UnsafeMutableRawPointer?
) {
    guard let refcon else { return }
    let observation = Unmanaged<SystemAXObservation>.fromOpaque(refcon).takeUnretainedValue()
    observation.handle(element: element, notification: notification as String)
}

final class SystemAXElementToken: AXElementToken {
    let raw: AXUIElement

    init(_ raw: AXUIElement) {
        self.raw = raw
    }

    func isSameElement(as other: any AXElementToken) -> Bool {
        guard let other = other as? SystemAXElementToken else { return false }
        return CFEqual(raw, other.raw)
    }

    var elementHash: Int {
        Int(truncatingIfNeeded: CFHash(raw))
    }
}

final class SystemWorkspaceBridge: AXWorkspaceBridge {
    private var observer: NSObjectProtocol?
    private var terminationObserver: NSObjectProtocol?

    var isAccessibilityTrusted: Bool {
        AccessibilityWatcher.isAccessibilityTrusted
    }

    func frontmostApplication() -> AXAppIdentity? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        return AXAppIdentity(pid: app.processIdentifier, bundleID: app.bundleIdentifier)
    }

    func observeActivation(_ handler: @escaping (AXAppIdentity?) -> Void) {
        stopObservingActivation()
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            handler(
                app.map { AXAppIdentity(pid: $0.processIdentifier, bundleID: $0.bundleIdentifier) }
            )
        }
    }

    func stopObservingActivation() {
        if let observer {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            self.observer = nil
        }
    }

    func observeTermination(_ handler: @escaping (pid_t) -> Void) {
        stopObservingTermination()
        terminationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { notification in
            guard
                let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            else {
                return
            }
            handler(app.processIdentifier)
        }
    }

    func stopObservingTermination() {
        if let terminationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(terminationObserver)
            self.terminationObserver = nil
        }
    }

    deinit {
        stopObservingActivation()
        stopObservingTermination()
    }
}

final class SystemAXBridge: AXBridge {
    struct AppElementCalls {
        var setMessagingTimeout: (AXUIElement, Float) -> Void
        var copyAttributeValue: (AXUIElement, CFString) -> (AXError, CFTypeRef?)
        var setAttributeValue: (AXUIElement, CFString, CFTypeRef) -> AXError

        static func live() -> AppElementCalls {
            AppElementCalls(
                setMessagingTimeout: { element, timeout in
                    _ = AXUIElementSetMessagingTimeout(element, timeout)
                },
                copyAttributeValue: { element, attribute in
                    var value: CFTypeRef?
                    let status = AXUIElementCopyAttributeValue(element, attribute, &value)
                    return (status, value)
                },
                setAttributeValue: { element, attribute, value in
                    AXUIElementSetAttributeValue(element, attribute, value)
                }
            )
        }
    }

    let settlePollInterval: TimeInterval
    let settleMaxAttempts: Int
    let pasteSettleMaxAttempts: Int
    private let appCalls: AppElementCalls

    init(
        settlePollInterval: TimeInterval = 0.005,
        settleMaxAttempts: Int = 10,
        pasteSettleMaxAttempts: Int = 30,
        appCalls: AppElementCalls = .live()
    ) {
        self.settlePollInterval = settlePollInterval
        self.settleMaxAttempts = settleMaxAttempts
        self.pasteSettleMaxAttempts = pasteSettleMaxAttempts
        self.appCalls = appCalls
    }

    static let defaultMessagingTimeout: Float = 0.3
    static let manualAXMessagingTimeout: Float = 0.05

    func focusedElement(pid: pid_t) -> (any AXElementToken)? {
        guard case .focused(let element) = readFocusedElement(pid: pid, timeout: Self.defaultMessagingTimeout) else {
            return nil
        }
        return element
    }

    func retryFocusedElement(pid: pid_t) -> AXFocusReadResult {
        readFocusedElement(pid: pid, timeout: Self.manualAXMessagingTimeout)
    }

    private func readFocusedElement(pid: pid_t, timeout: Float) -> AXFocusReadResult {
        let appElement = AXUIElementCreateApplication(pid)
        appCalls.setMessagingTimeout(appElement, timeout)
        let (status, focused) = appCalls.copyAttributeValue(
            appElement,
            kAXFocusedUIElementAttribute as CFString
        )
        if status == .cannotComplete {
            return .cannotComplete
        }
        guard status == .success, let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else {
            return .empty
        }
        let element = unsafeBitCast(focused, to: AXUIElement.self)
        return .focused(SystemAXElementToken(element))
    }

    func manualAccessibilityState(pid: pid_t) -> AXManualAccessibilityProbeResult {
        let appElement = AXUIElementCreateApplication(pid)
        appCalls.setMessagingTimeout(appElement, Self.manualAXMessagingTimeout)
        let (status, raw) = appCalls.copyAttributeValue(appElement, "AXManualAccessibility" as CFString)
        switch status {
        case .success:
            guard let raw, CFGetTypeID(raw) == CFBooleanGetTypeID() else {
                return .unsupported
            }
            return CFBooleanGetValue(unsafeBitCast(raw, to: CFBoolean.self)) ? .enabled : .disabled
        case .cannotComplete:
            return .cannotComplete
        default:
            return .unsupported
        }
    }

    /// Electron disables renderer accessibility until an AX client flips AXManualAccessibility
    /// to true (https://www.electronjs.org/docs/latest/tutorial/accessibility).
    func enableManualAccessibility(pid: pid_t) -> AXManualAccessibilityEnableResult {
        let appElement = AXUIElementCreateApplication(pid)
        appCalls.setMessagingTimeout(appElement, Self.manualAXMessagingTimeout)
        let status = appCalls.setAttributeValue(
            appElement,
            "AXManualAccessibility" as CFString,
            kCFBooleanTrue
        )
        switch status {
        case .success:
            return .succeeded
        case .cannotComplete:
            return .cannotComplete
        default:
            return .failed
        }
    }

    func metadata(of element: any AXElementToken) -> AXFieldMetadata {
        guard let token = element as? SystemAXElementToken else {
            return AXFieldMetadata(
                role: nil,
                subrole: nil,
                placeholder: nil,
                title: nil,
                help: nil,
                description: nil
            )
        }
        return AXFieldMetadata(
            role: stringAttribute(token.raw, kAXRoleAttribute as String),
            subrole: stringAttribute(token.raw, kAXSubroleAttribute as String),
            placeholder: stringAttribute(token.raw, kAXPlaceholderValueAttribute as String),
            title: stringAttribute(token.raw, kAXTitleAttribute as String),
            help: stringAttribute(token.raw, kAXHelpAttribute as String),
            description: stringAttribute(token.raw, kAXDescriptionAttribute as String)
        )
    }

    func readValue(of element: any AXElementToken) -> String? {
        guard let token = element as? SystemAXElementToken else { return nil }
        return stringAttribute(token.raw, kAXValueAttribute as String)
    }

    func readSelection(of element: any AXElementToken) -> NSRange? {
        guard let token = element as? SystemAXElementToken,
            let value = copyAXValueAttribute(token.raw, kAXSelectedTextRangeAttribute as String)
        else {
            return nil
        }
        var range = CFRange()
        guard AXValueGetValue(value, .cfRange, &range) else { return nil }
        return NSRange(location: range.location, length: range.length)
    }

    func readSelectedText(of element: any AXElementToken) -> String? {
        guard let token = element as? SystemAXElementToken else { return nil }
        return stringAttribute(token.raw, kAXSelectedTextAttribute as String)
    }

    func readFrame(of element: any AXElementToken) -> CGRect? {
        guard let token = element as? SystemAXElementToken,
            let positionValue = copyAXValueAttribute(token.raw, kAXPositionAttribute as String),
            let sizeValue = copyAXValueAttribute(token.raw, kAXSizeAttribute as String)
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

    func boundsForRange(_ range: NSRange, of element: any AXElementToken) -> CGRect? {
        guard let token = element as? SystemAXElementToken,
            let rangeValue = makeAXRange(range)
        else {
            return nil
        }
        var result: CFTypeRef?
        let status = AXUIElementCopyParameterizedAttributeValue(
            token.raw,
            kAXBoundsForRangeParameterizedAttribute as CFString,
            rangeValue,
            &result
        )
        guard status == .success, let result, CFGetTypeID(result) == AXValueGetTypeID() else {
            return nil
        }
        let axValue = unsafeBitCast(result, to: AXValue.self)
        var rect = CGRect.zero
        guard AXValueGetValue(axValue, .cgRect, &rect) else { return nil }
        return appKitRect(origin: rect.origin, size: rect.size)
    }

    func setValue(_ value: String, on element: any AXElementToken) -> Bool {
        guard let token = element as? SystemAXElementToken else { return false }
        return AXUIElementSetAttributeValue(token.raw, kAXValueAttribute as CFString, value as CFString) == .success
    }

    func setSelectedRange(_ range: NSRange, on element: any AXElementToken) -> Bool {
        guard let token = element as? SystemAXElementToken,
            let rangeValue = makeAXRange(range)
        else {
            return false
        }
        return AXUIElementSetAttributeValue(
            token.raw,
            kAXSelectedTextRangeAttribute as CFString,
            rangeValue
        ) == .success
    }

    func setSelectedText(_ text: String, on element: any AXElementToken) -> Bool {
        guard let token = element as? SystemAXElementToken else { return false }
        return AXUIElementSetAttributeValue(
            token.raw,
            kAXSelectedTextAttribute as CFString,
            text as CFString
        ) == .success
    }

    func performPasteMenuAction(for pid: pid_t) -> Bool {
        let menus = menuBarMenus(for: pid)
        let allItems = menus.flatMap { $0.items }
        if let shortcutItem = allItems.first(where: { item in
            isMenuItem(item)
                && isMenuItemEnabled(item)
                && hasCommandCharacter(item, matching: "V")
                && intAttribute(item, kAXMenuItemCmdModifiersAttribute as String) == 0
        }) {
            return pressMenuItem(shortcutItem)
        }
        guard let editItems = editMenuItems(in: menus) else { return false }
        guard
            let titleItem = editItems.first(where: { item in
                isMenuItem(item)
                    && isMenuItemEnabled(item)
                    && matchesTitle(item, candidates: ["Paste", "Wklej"])
            })
        else {
            return false
        }
        return pressMenuItem(titleItem)
    }

    func performDeleteMenuAction(for pid: pid_t) -> Bool {
        let menus = menuBarMenus(for: pid)
        guard let editItems = editMenuItems(in: menus) else { return false }
        guard
            let item = editItems.first(where: { item in
                isMenuItem(item)
                    && isMenuItemEnabled(item)
                    && matchesTitle(item, candidates: ["Delete", "Usuń"])
                    && hasNoCommandCharacter(item)
            })
        else {
            return false
        }
        return pressMenuItem(item)
    }

    private func copyAttribute(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        guard status == .success else { return nil }
        return value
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

    private func makeAXRange(_ range: NSRange) -> AXValue? {
        var cfRange = CFRange(location: range.location, length: range.length)
        return AXValueCreate(.cfRange, &cfRange)
    }

    private func appKitRect(origin: CGPoint, size: CGSize) -> CGRect? {
        guard origin.x.isFinite, origin.y.isFinite, size.width.isFinite, size.height.isFinite else { return nil }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        guard primaryHeight > 0 else { return nil }
        let y = primaryHeight - origin.y - size.height
        return CGRect(x: origin.x, y: y, width: size.width, height: size.height)
    }

    private struct MenuSection {
        let title: String
        let items: [AXUIElement]
    }

    private func menuBarMenus(for pid: pid_t) -> [MenuSection] {
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, 0.3)
        guard let rawMenuBar = copyAttribute(appElement, kAXMenuBarAttribute as String),
            CFGetTypeID(rawMenuBar) == AXUIElementGetTypeID()
        else {
            return []
        }
        let menuBar = unsafeBitCast(rawMenuBar, to: AXUIElement.self)
        var sections: [MenuSection] = []
        for topLevelItem in elementChildren(of: menuBar) {
            var submenu: AXUIElement?
            for child in elementChildren(of: topLevelItem) {
                if stringAttribute(child, kAXRoleAttribute as String) == (kAXMenuRole as String) {
                    submenu = child
                    break
                }
            }
            guard let submenu else { continue }
            let title = stringAttribute(topLevelItem, kAXTitleAttribute as String) ?? ""
            sections.append(MenuSection(title: title, items: elementChildren(of: submenu)))
        }
        return sections
    }

    private func editMenuItems(in menus: [MenuSection]) -> [AXUIElement]? {
        menus.first { section in
            section.title.caseInsensitiveCompare("Edit") == .orderedSame
                || section.title.caseInsensitiveCompare("Edycja") == .orderedSame
        }?.items
    }

    private func elementChildren(of element: AXUIElement) -> [AXUIElement] {
        guard let raw = copyAttribute(element, kAXChildrenAttribute as String),
            CFGetTypeID(raw) == CFArrayGetTypeID()
        else {
            return []
        }
        let array = unsafeBitCast(raw, to: CFArray.self)
        let count = CFArrayGetCount(array)
        var children: [AXUIElement] = []
        children.reserveCapacity(count)
        for index in 0..<count {
            guard let pointer = CFArrayGetValueAtIndex(array, index) else { continue }
            let child = Unmanaged<AXUIElement>.fromOpaque(pointer).takeUnretainedValue()
            if CFGetTypeID(child) == AXUIElementGetTypeID() {
                children.append(child)
            }
        }
        return children
    }

    private func isMenuItem(_ element: AXUIElement) -> Bool {
        stringAttribute(element, kAXRoleAttribute as String) == (kAXMenuItemRole as String)
    }

    private func isMenuItemEnabled(_ element: AXUIElement) -> Bool {
        boolAttribute(element, kAXEnabledAttribute as String) ?? true
    }

    private func hasCommandCharacter(_ element: AXUIElement, matching expected: String) -> Bool {
        guard let value = stringAttribute(element, kAXMenuItemCmdCharAttribute as String) else {
            return false
        }
        return value.caseInsensitiveCompare(expected) == .orderedSame
    }

    private func matchesTitle(_ element: AXUIElement, candidates: [String]) -> Bool {
        let title = stringAttribute(element, kAXTitleAttribute as String) ?? ""
        return candidates.contains { candidate in
            title.caseInsensitiveCompare(candidate) == .orderedSame
        }
    }

    private func hasNoCommandCharacter(_ element: AXUIElement) -> Bool {
        let commandChar = stringAttribute(element, kAXMenuItemCmdCharAttribute as String) ?? ""
        return commandChar.isEmpty
    }

    private func pressMenuItem(_ item: AXUIElement) -> Bool {
        AXUIElementPerformAction(item, kAXPressAction as CFString) == .success
    }

    private func boolAttribute(_ element: AXUIElement, _ attribute: String) -> Bool? {
        guard let raw = copyAttribute(element, attribute) else { return nil }
        guard CFGetTypeID(raw) == CFBooleanGetTypeID() else { return nil }
        return CFBooleanGetValue(unsafeBitCast(raw, to: CFBoolean.self))
    }

    private func intAttribute(_ element: AXUIElement, _ attribute: String) -> Int? {
        guard let raw = copyAttribute(element, attribute) else { return nil }
        return (raw as? NSNumber)?.intValue
    }
}

final class SystemAXObservation: AXObservationBridge {
    var onFocusChanged: (() -> Void)?
    var onElementNotification: ((any AXElementToken, String) -> Void)?

    private var observer: AXObserver?
    private var appElement: AXUIElement?
    private var observedElements: [SystemAXElementToken] = []

    func attach(pid: pid_t) -> Bool {
        detach()
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.3)
        var created: AXObserver?
        let status = AXObserverCreate(pid, reedAXObserverCallback, &created)
        guard status == .success, let created else { return false }
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        AXObserverAddNotification(created, app, kAXFocusedUIElementChangedNotification as CFString, refcon)
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(created), .commonModes)
        observer = created
        appElement = app
        return true
    }

    func detach() {
        guard let observer else { return }
        if let appElement {
            AXObserverRemoveNotification(observer, appElement, kAXFocusedUIElementChangedNotification as CFString)
        }
        for element in observedElements {
            AXObserverRemoveNotification(observer, element.raw, kAXValueChangedNotification as CFString)
            AXObserverRemoveNotification(observer, element.raw, kAXSelectedTextChangedNotification as CFString)
            AXObserverRemoveNotification(observer, element.raw, kAXUIElementDestroyedNotification as CFString)
        }
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        observedElements = []
        self.observer = nil
        appElement = nil
    }

    func observe(element: any AXElementToken) {
        guard let token = element as? SystemAXElementToken, let observer else { return }
        if observedElements.contains(where: { $0.isSameElement(as: token) }) { return }
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        AXObserverAddNotification(observer, token.raw, kAXValueChangedNotification as CFString, refcon)
        AXObserverAddNotification(observer, token.raw, kAXSelectedTextChangedNotification as CFString, refcon)
        AXObserverAddNotification(observer, token.raw, kAXUIElementDestroyedNotification as CFString, refcon)
        observedElements.append(token)
    }

    func unobserve(element: any AXElementToken) {
        guard let observer, let index = observedElements.firstIndex(where: { $0.isSameElement(as: element) }) else {
            return
        }
        let token = observedElements.remove(at: index)
        AXObserverRemoveNotification(observer, token.raw, kAXValueChangedNotification as CFString)
        AXObserverRemoveNotification(observer, token.raw, kAXSelectedTextChangedNotification as CFString)
        AXObserverRemoveNotification(observer, token.raw, kAXUIElementDestroyedNotification as CFString)
    }

    fileprivate func handle(element: AXUIElement, notification: String) {
        if notification == (kAXFocusedUIElementChangedNotification as String) {
            onFocusChanged?()
            return
        }
        onElementNotification?(SystemAXElementToken(element), notification)
    }
}

/// Event-driven Accessibility watcher. It subscribes only to AX value/selection/focus notifications
/// and never installs key event taps or records keystrokes.
public final class AccessibilityWatcher {
    public var policyProvider: () -> ExclusionPolicy
    public var onFieldChanged: ((FieldSnapshot) -> Void)?
    public var onSelectionChanged: ((NSRange) -> Void)?
    public var onFocusLost: (() -> Void)?
    public var onDeferredCheckReady: ((FieldSnapshot) -> Void)?

    public private(set) var isRunning = false

    typealias FocusRetryScheduler = (_ delay: TimeInterval, _ action: @escaping () -> Void) -> (() -> Void)

    static let mainQueueFocusRetryScheduler: FocusRetryScheduler = { delay, action in
        let workItem = DispatchWorkItem(block: action)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
        return { workItem.cancel() }
    }

    private enum ManualAXPhase: Equatable {
        case probe
        case enable
        case readFocus(returnToProbeIfEmpty: Bool)
    }

    private struct ManualAXLoopState {
        let generation: UInt64
        let pid: pid_t
        let bundleID: String
        var phase: ManualAXPhase
        var remainingTicks: Int
        var runCheckOnFocus: Bool
        var cancelScheduledTick: (() -> Void)?
    }

    private let workspace: any AXWorkspaceBridge
    private let ax: any AXBridge
    private let observation: any AXObservationBridge
    private let pasteboard: any ScopedPasteboard
    private let focusRetryMaxAttempts: Int
    private let focusRetryDelay: TimeInterval
    private let scheduleFocusRetryWork: FocusRetryScheduler
    private var manualAXLoop: ManualAXLoopState?
    private var manualAXGeneration: UInt64 = 0
    private var manualAXEnabledProcesses: [pid_t: String] = [:]
    private var focusedElement: (any AXElementToken)?
    private var observedPID: pid_t = 0
    private var attachedBundleID: String = ""
    private var lastValue: String?
    private var lastSelection: NSRange?
    private var lastFieldID: String?
    private var activeSentenceRange: NSRange?
    private var hasActiveField = false
    private var isApplyingReplacement = false
    private var pendingReplacementText: String?
    private var pendingReplacementFieldID: String?
    private let ownPID = ProcessInfo.processInfo.processIdentifier

    private struct ReplacementPlan {
        let sentenceRange: NSRange
        let oldSentence: String
        let newSentence: String
        let selection: NSRange
    }

    private struct ValidatedSelectiveEdit {
        let fieldRange: NSRange
        let originalText: String
        let replacement: String
    }

    public init(
        policyProvider: @escaping () -> ExclusionPolicy = { ExclusionPolicy() },
        pasteboard: any ScopedPasteboard = SystemScopedPasteboard()
    ) {
        self.policyProvider = policyProvider
        self.workspace = SystemWorkspaceBridge()
        self.ax = SystemAXBridge()
        self.observation = SystemAXObservation()
        self.pasteboard = pasteboard
        self.focusRetryMaxAttempts = 15
        self.focusRetryDelay = 0.1
        self.scheduleFocusRetryWork = Self.mainQueueFocusRetryScheduler
        configureObservation()
    }

    init(
        policyProvider: @escaping () -> ExclusionPolicy = { ExclusionPolicy() },
        workspace: any AXWorkspaceBridge,
        ax: any AXBridge,
        observation: any AXObservationBridge,
        pasteboard: any ScopedPasteboard = SystemScopedPasteboard(),
        focusRetryMaxAttempts: Int = 15,
        focusRetryDelay: TimeInterval = 0.1,
        focusRetryScheduler: @escaping FocusRetryScheduler = AccessibilityWatcher.mainQueueFocusRetryScheduler
    ) {
        self.policyProvider = policyProvider
        self.workspace = workspace
        self.ax = ax
        self.observation = observation
        self.pasteboard = pasteboard
        self.focusRetryMaxAttempts = focusRetryMaxAttempts
        self.focusRetryDelay = focusRetryDelay
        self.scheduleFocusRetryWork = focusRetryScheduler
        configureObservation()
    }

    private func configureObservation() {
        observation.onFocusChanged = { [weak self] in
            self?.refreshFocusedElement(startManualAXLoopIfMissing: false)
        }
        observation.onElementNotification = { [weak self] element, notification in
            self?.handleAXNotification(element: element, notification: notification)
        }
    }

    deinit {
        cancelManualAXLoop()
        observation.detach()
        workspace.stopObservingActivation()
        workspace.stopObservingTermination()
    }

    public static var isAccessibilityTrusted: Bool {
        guard
            !LaunchPresentation.isForcedUntrustedForTest(
                environment: ProcessInfo.processInfo.environment
            )
        else { return false }
        return AXIsProcessTrusted()
    }

    public func start() {
        guard !isRunning else { return }
        isRunning = true
        workspace.observeActivation { [weak self] app in
            self?.attach(to: app)
        }
        workspace.observeTermination { [weak self] pid in
            guard let self else { return }
            self.manualAXEnabledProcesses.removeValue(forKey: pid)
            if self.manualAXLoop?.pid == pid {
                self.cancelManualAXLoop()
            }
        }
        attach(to: workspace.frontmostApplication())
    }

    public func retryAttachment() {
        guard isRunning, workspace.isAccessibilityTrusted else { return }
        attach(to: workspace.frontmostApplication())
    }

    /// Keeps observation aligned with real AX trust after a grant or revocation.
    public func syncAccessibilityTrust(isTrusted: Bool) {
        guard isRunning else { return }
        guard isTrusted, workspace.isAccessibilityTrusted else {
            detachObserver()
            notifyFocusLostIfNeeded()
            return
        }
        retryAttachment()
    }

    public func stop() {
        guard isRunning else { return }
        isRunning = false
        workspace.stopObservingActivation()
        workspace.stopObservingTermination()
        detachObserver()
        manualAXEnabledProcesses.removeAll()
        notifyFocusLostIfNeeded()
    }

    // MARK: - Attaching

    private func attach(to app: AXAppIdentity?, refreshFocus: Bool = true) {
        detachObserver()
        notifyFocusLostIfNeeded()

        guard let app, app.pid > 0, app.pid != ownPID else { return }
        guard workspace.isAccessibilityTrusted else { return }
        guard let bundleID = app.bundleID, !bundleID.isEmpty else { return }
        guard !policyProvider().isAppExcluded(bundleID) else { return }
        guard observation.attach(pid: app.pid) else { return }

        observedPID = app.pid
        attachedBundleID = bundleID
        if refreshFocus {
            refreshFocusedElement(startManualAXLoopIfMissing: true)
        }
    }

    private func detachObserver() {
        cancelManualAXLoop()
        observation.detach()
        focusedElement = nil
        observedPID = 0
        attachedBundleID = ""
        lastValue = nil
        lastSelection = nil
        lastFieldID = nil
        activeSentenceRange = nil
        pendingReplacementText = nil
        pendingReplacementFieldID = nil
        isApplyingReplacement = false
    }

    private func clearFocusedField() {
        if let focusedElement {
            observation.unobserve(element: focusedElement)
        }
        focusedElement = nil
        lastValue = nil
        lastSelection = nil
        lastFieldID = nil
        activeSentenceRange = nil
        pendingReplacementText = nil
        pendingReplacementFieldID = nil
        notifyFocusLostIfNeeded()
    }

    private func refreshFocusedElement(startManualAXLoopIfMissing: Bool) {
        guard isRunning, observedPID != 0, isCurrentFrontmostAllowed() else {
            cancelManualAXLoop()
            clearFocusedField()
            return
        }
        guard let newElement = ax.focusedElement(pid: observedPID) else {
            clearFocusedField()
            if startManualAXLoopIfMissing {
                startManualAXLoop(pid: observedPID, bundleID: attachedBundleID)
            }
            return
        }
        _ = attachFocusedElement(newElement)
    }

    private func attachFocusedElement(_ newElement: any AXElementToken) -> FieldSnapshot? {
        cancelManualAXLoop()
        if let old = focusedElement, old.isSameElement(as: newElement) {
            return nil
        }
        if let old = focusedElement {
            observation.unobserve(element: old)
        }
        notifyFocusLostIfNeeded()
        lastValue = nil
        lastSelection = nil
        lastFieldID = nil
        activeSentenceRange = nil

        guard allowedPolicy(for: newElement) != nil else {
            focusedElement = nil
            notifyFocusLostIfNeeded()
            return nil
        }
        focusedElement = newElement
        observation.observe(element: newElement)
        guard let snapshot = makeAllowedSnapshot(for: newElement) else {
            observation.unobserve(element: newElement)
            focusedElement = nil
            notifyFocusLostIfNeeded()
            return nil
        }
        lastValue = snapshot.text
        lastSelection = snapshot.selection
        lastFieldID = snapshot.fieldID
        hasActiveField = true
        activeSentenceRange = nil
        return snapshot
    }

    private func startManualAXLoop(pid: pid_t, bundleID: String, runCheckOnFocus: Bool = false) {
        guard isRunning, pid > 0, pid == observedPID, bundleID == attachedBundleID else { return }
        guard focusRetryMaxAttempts > 0 else { return }
        if manualAXLoop != nil {
            if runCheckOnFocus {
                manualAXLoop?.runCheckOnFocus = true
            }
            return
        }
        guard isCurrentFrontmostAllowed() else { return }

        manualAXGeneration &+= 1
        let generation = manualAXGeneration
        let initialPhase: ManualAXPhase =
            manualAXEnabledProcesses[pid] == bundleID
            ? .readFocus(returnToProbeIfEmpty: false)
            : .probe
        manualAXLoop = ManualAXLoopState(
            generation: generation,
            pid: pid,
            bundleID: bundleID,
            phase: initialPhase,
            remainingTicks: focusRetryMaxAttempts,
            runCheckOnFocus: runCheckOnFocus,
            cancelScheduledTick: nil
        )
        scheduleNextManualAXTick(generation: generation)
    }

    private func scheduleNextManualAXTick(generation: UInt64) {
        guard let loop = manualAXLoop, loop.generation == generation, loop.remainingTicks > 0 else {
            cancelManualAXLoop()
            return
        }
        var fired = false
        let cancel = scheduleFocusRetryWork(focusRetryDelay) { [weak self] in
            fired = true
            self?.runManualAXTick(generation: generation)
        }
        if !fired, manualAXLoop?.generation == generation {
            manualAXLoop?.cancelScheduledTick = cancel
        }
    }

    private func runManualAXTick(generation: UInt64) {
        guard var loop = manualAXLoop, loop.generation == generation else { return }
        loop.cancelScheduledTick = nil
        guard isRunning,
            observedPID == loop.pid,
            attachedBundleID == loop.bundleID,
            isCurrentFrontmostAllowed()
        else {
            cancelManualAXLoop()
            clearFocusedField()
            return
        }
        loop.remainingTicks -= 1
        manualAXLoop = loop

        let nextPhase: ManualAXPhase?
        switch loop.phase {
        case .probe:
            switch ax.manualAccessibilityState(pid: loop.pid) {
            case .disabled:
                nextPhase = .enable
            case .enabled:
                nextPhase = .readFocus(returnToProbeIfEmpty: false)
            case .cannotComplete:
                nextPhase = .probe
            case .unsupported:
                nextPhase = nil
            }

        case .enable:
            switch ax.enableManualAccessibility(pid: loop.pid) {
            case .succeeded:
                manualAXEnabledProcesses[loop.pid] = loop.bundleID
                nextPhase = .readFocus(returnToProbeIfEmpty: false)
            case .cannotComplete:
                nextPhase = .readFocus(returnToProbeIfEmpty: true)
            case .failed:
                nextPhase = nil
            }

        case .readFocus(let returnToProbeIfEmpty):
            switch ax.retryFocusedElement(pid: loop.pid) {
            case .focused(let element):
                let shouldRunCheck = loop.runCheckOnFocus
                cancelManualAXLoop()
                let snapshot = attachFocusedElement(element)
                if shouldRunCheck, let snapshot, isCurrentFrontmostAllowed() {
                    let excerpt = SentenceSegmenter.excerpt(in: snapshot.text, around: snapshot.selection)
                    activeSentenceRange = excerpt.range
                    onDeferredCheckReady?(snapshot.withSentenceRange(excerpt.range))
                }
                return
            case .empty:
                clearFocusedField()
                nextPhase = returnToProbeIfEmpty ? .probe : .readFocus(returnToProbeIfEmpty: false)
            case .cannotComplete:
                nextPhase = .readFocus(returnToProbeIfEmpty: returnToProbeIfEmpty)
            }
        }

        // Recheck that no callback or re-entry cancelled or replaced this loop during the AX call.
        guard manualAXLoop?.generation == generation else { return }
        guard let nextPhase, loop.remainingTicks > 0 else {
            cancelManualAXLoop()
            return
        }
        manualAXLoop?.phase = nextPhase
        scheduleNextManualAXTick(generation: generation)
    }

    private func cancelManualAXLoop() {
        manualAXGeneration &+= 1
        let cancel = manualAXLoop?.cancelScheduledTick
        manualAXLoop = nil
        cancel?()
    }

    // MARK: - AX notifications

    func handleAXNotification(element: AXUIElement, notification: String) {
        handleAXNotification(element: SystemAXElementToken(element), notification: notification)
    }

    func handleAXNotification(element: any AXElementToken, notification: String) {
        guard isRunning else { return }
        if notification == (kAXFocusedUIElementChangedNotification as String) {
            refreshFocusedElement(startManualAXLoopIfMissing: false)
            return
        }
        guard let focusedElement, focusedElement.isSameElement(as: element) else { return }
        guard isCurrentFrontmostAllowed() else {
            clearFocusedField()
            return
        }
        if notification == (kAXUIElementDestroyedNotification as String) {
            clearFocusedField()
            return
        }
        if notification == (kAXValueChangedNotification as String) {
            valueChanged(on: focusedElement)
            return
        }
        if notification == (kAXSelectedTextChangedNotification as String) {
            selectionChanged(on: focusedElement)
        }
    }

    private func valueChanged(on element: any AXElementToken) {
        guard isCurrentFrontmostAllowed() else {
            clearFocusedField()
            return
        }
        guard let snapshot = makeAllowedSnapshot(for: element) else {
            clearFocusedField()
            return
        }
        if isApplyingReplacement
            || (pendingReplacementText == snapshot.text && pendingReplacementFieldID == snapshot.fieldID)
        {
            lastValue = snapshot.text
            lastSelection = snapshot.selection
            lastFieldID = snapshot.fieldID
            hasActiveField = true
            return
        }
        if let lastValue, snapshot.fieldID == lastFieldID, snapshot.text == lastValue {
            if snapshot.selection != lastSelection {
                lastSelection = snapshot.selection
                activeSentenceRange = nil
                onSelectionChanged?(snapshot.selection)
            }
            return
        }

        let previousText = lastValue
        let changedRange = previousText.map { SentenceSegmenter.changedRange(from: $0, to: snapshot.text) }
        let excerpt = SentenceSegmenter.excerpt(
            in: snapshot.text,
            around: snapshot.selection,
            changedRange: changedRange,
            previousText: previousText
        )
        lastValue = snapshot.text
        lastSelection = snapshot.selection
        lastFieldID = snapshot.fieldID
        activeSentenceRange = excerpt.range
        hasActiveField = true
        onFieldChanged?(snapshot.withSentenceRange(excerpt.range))
    }

    private func selectionChanged(on element: any AXElementToken) {
        guard isCurrentFrontmostAllowed() else {
            clearFocusedField()
            return
        }
        guard allowedPolicy(for: element) != nil else {
            clearFocusedField()
            return
        }
        guard !isApplyingReplacement else { return }
        guard let raw = ax.readSelection(of: element), raw.location != NSNotFound, raw.location >= 0, raw.length >= 0
        else {
            return
        }
        let length = (lastValue as NSString?)?.length ?? 0
        let location = min(raw.location, length)
        let selection = NSRange(location: location, length: min(raw.length, length - location))
        if selection != lastSelection {
            lastSelection = selection
            activeSentenceRange = nil
            onSelectionChanged?(selection)
        }
    }

    private func notifyFocusLostIfNeeded() {
        guard hasActiveField else { return }
        hasActiveField = false
        onFocusLost?()
    }

    // MARK: - Reading fields

    private func allowedPolicy(for element: any AXElementToken, bundleID: String? = nil) -> ExclusionPolicy? {
        let policy = policyProvider()
        let resolvedBundleID = bundleID ?? attachedBundleID
        guard !resolvedBundleID.isEmpty, !policy.isAppExcluded(resolvedBundleID) else { return nil }
        let metadata = ax.metadata(of: element)
        guard
            policy.allowsField(
                bundleID: resolvedBundleID,
                role: metadata.role,
                subrole: metadata.subrole,
                placeholder: metadata.placeholder,
                title: metadata.title,
                help: metadata.help,
                description: metadata.description
            )
        else {
            return nil
        }
        return policy
    }

    private func isCurrentFrontmostAllowed() -> Bool {
        guard workspace.isAccessibilityTrusted else { return false }
        guard let front = workspace.frontmostApplication(),
            front.pid == observedPID,
            let bundle = front.bundleID,
            !bundle.isEmpty,
            bundle == attachedBundleID
        else {
            return false
        }
        return !policyProvider().isAppExcluded(bundle)
    }

    private func makeAllowedSnapshot(
        for element: any AXElementToken,
        pid: pid_t? = nil,
        bundleID: String? = nil
    ) -> FieldSnapshot? {
        let resolvedBundleID = bundleID ?? attachedBundleID
        guard allowedPolicy(for: element, bundleID: resolvedBundleID) != nil else { return nil }
        guard let value = ax.readValue(of: element) else { return nil }
        let length = (value as NSString).length
        var selection = ax.readSelection(of: element) ?? NSRange(location: length, length: 0)
        if selection.location == NSNotFound || selection.location < 0 {
            selection = NSRange(location: length, length: 0)
        }
        let clampedLocation = min(max(0, selection.location), length)
        let clampedLength = min(max(0, selection.length), length - clampedLocation)
        selection = NSRange(location: clampedLocation, length: clampedLength)
        let fieldFrame = ax.readFrame(of: element).flatMap { rect in
            rect.origin.x.isFinite && rect.origin.y.isFinite
                && rect.size.width.isFinite && rect.size.height.isFinite
                && rect.size.width > 0 && rect.size.height > 0
                ? rect : nil
        }
        let caretRect = readCaretBounds(element, selection: selection, textLength: length)
        let fieldID = "\(pid ?? observedPID):\(element.elementHash)"
        return FieldSnapshot(
            fieldID: fieldID,
            appBundleID: resolvedBundleID,
            text: value,
            selection: selection,
            fieldFrame: fieldFrame,
            caretRect: caretRect
        )
    }

    private func readCaretBounds(
        _ element: any AXElementToken,
        selection: NSRange,
        textLength: Int
    ) -> CGRect? {
        guard textLength > 0 else { return nil }
        let location = min(max(0, selection.location), textLength)
        let length = min(max(0, selection.length), textLength - location)
        var candidates = [NSRange(location: location, length: length)]
        if length == 0 {
            if location < textLength {
                candidates.append(NSRange(location: location, length: 1))
            }
            if location > 0 {
                candidates.append(NSRange(location: location - 1, length: 1))
            }
        }
        for candidate in candidates {
            if let rect = ax.boundsForRange(candidate, of: element), isValidRect(rect) {
                return rect
            }
        }
        return nil
    }

    /// Live snapshot used right before applying a suggestion.
    public func currentFocusedSnapshot() -> FieldSnapshot? {
        guard isRunning, observedPID != 0, isCurrentFrontmostAllowed(), let focusedElement else { return nil }
        guard let fresh = ax.focusedElement(pid: observedPID), fresh.isSameElement(as: focusedElement) else {
            return nil
        }
        guard let liveFieldID = lastFieldID, let snapshot = makeAllowedSnapshot(for: fresh) else { return nil }
        guard snapshot.fieldID == liveFieldID else { return nil }
        return snapshot.withSentenceRange(activeSentenceRange)
    }

    /// Reads the live focused editable field from the frontmost allowed app on demand.
    /// Works even when the field already had text before the app attached, or was just edited.
    public func captureCurrentFocusedSnapshot() -> FieldSnapshot? {
        guard isRunning, workspace.isAccessibilityTrusted else { return nil }
        guard let front = workspace.frontmostApplication(),
            front.pid > 0,
            front.pid != ownPID,
            let bundleID = front.bundleID,
            !bundleID.isEmpty
        else { return nil }
        let policy = policyProvider()
        guard !policy.isAppExcluded(bundleID) else { return nil }

        if front.pid != observedPID || bundleID != attachedBundleID {
            attach(to: front, refreshFocus: false)
        }
        guard observedPID == front.pid, attachedBundleID == bundleID else { return nil }
        guard let element = ax.focusedElement(pid: front.pid) else {
            startManualAXLoop(pid: front.pid, bundleID: bundleID, runCheckOnFocus: true)
            return nil
        }
        cancelManualAXLoop()
        guard allowedPolicy(for: element, bundleID: bundleID) != nil else { return nil }
        guard let snapshot = makeAllowedSnapshot(for: element, pid: front.pid, bundleID: bundleID) else {
            return nil
        }
        let excerpt = SentenceSegmenter.excerpt(in: snapshot.text, around: snapshot.selection)
        if let old = focusedElement, !old.isSameElement(as: element) {
            observation.unobserve(element: old)
        }
        observation.observe(element: element)
        focusedElement = element
        lastValue = snapshot.text
        lastSelection = snapshot.selection
        lastFieldID = snapshot.fieldID
        activeSentenceRange = excerpt.range
        hasActiveField = true
        return snapshot.withSentenceRange(excerpt.range)
    }

    // MARK: - Replacing fields

    /// Replaces text only after re-acquiring the frontmost app, focused element, policy, content and selection.
    public func replaceFocusedText(_ replacement: TextReplacement) -> Bool {
        guard isRunning, observedPID != 0, isCurrentFrontmostAllowed(), workspace.isAccessibilityTrusted else {
            return false
        }
        guard replacement.appBundleID == attachedBundleID, let focusedElement else { return false }
        guard let fresh = ax.focusedElement(pid: observedPID), fresh.isSameElement(as: focusedElement) else {
            return false
        }
        guard let liveFieldID = lastFieldID, let live = makeAllowedSnapshot(for: fresh) else { return false }
        guard live.fieldID == liveFieldID,
            live.fieldID == replacement.fieldID,
            live.text == replacement.expectedText,
            live.selection == replacement.expectedSelection,
            live.appBundleID == replacement.appBundleID
        else {
            return false
        }
        guard let plan = makeReplacementPlan(replacement) else { return false }

        isApplyingReplacement = true
        pendingReplacementText = replacement.newText
        pendingReplacementFieldID = live.fieldID
        defer {
            isApplyingReplacement = false
            pendingReplacementText = nil
            pendingReplacementFieldID = nil
        }

        var pasteboardSnapshot: PasteboardSnapshot?
        var writtenChangeCount: Int?
        defer {
            if let snapshot = pasteboardSnapshot {
                pasteboard.restore(snapshot, expectedChangeCount: writtenChangeCount)
            }
        }

        let expectedLength = (replacement.expectedText as NSString).length
        var selectionDelta: Int?

        // Step A: apply validated word-level edits from the end so earlier offsets stay valid.
        if let edits = validatedSelectiveEdits(replacement.edits, plan: plan, fieldLength: expectedLength) {
            var mutated = false
            var failedBeforeMutation = false
            let expectedValue = NSMutableString(string: replacement.expectedText)
            for edit in edits.reversed() {
                guard
                    selectVerifiedRange(
                        edit.fieldRange,
                        expectedSubstring: edit.originalText,
                        in: expectedValue as String,
                        delta: &selectionDelta,
                        on: fresh
                    )
                else {
                    if mutated {
                        restoreExpectedSelectionAndRefresh(replacement.expectedSelection, on: fresh)
                        return false
                    }
                    failedBeforeMutation = true
                    break
                }
                let expectedAfterEdit = NSMutableString(string: expectedValue as String)
                expectedAfterEdit.replaceCharacters(in: edit.fieldRange, with: edit.replacement)
                let expectedAfterEditText = expectedAfterEdit as String
                let pureAXSucceeded =
                    ax.setSelectedText(edit.replacement, on: fresh)
                    && waitForValue(expectedAfterEditText, on: fresh)
                if !pureAXSucceeded {
                    guard
                        attemptMenuFallback(
                            replacementText: edit.replacement,
                            expectedValue: expectedAfterEditText,
                            snapshot: &pasteboardSnapshot,
                            writtenChangeCount: &writtenChangeCount,
                            on: fresh
                        )
                    else {
                        restoreExpectedSelectionAndRefresh(replacement.expectedSelection, on: fresh)
                        return false
                    }
                }
                mutated = true
                expectedValue.replaceCharacters(in: edit.fieldRange, with: edit.replacement)
            }
            if !failedBeforeMutation {
                let finalSelection = offsetSelection(plan.selection, by: selectionDelta)
                if ax.setSelectedRange(finalSelection, on: fresh) {
                    _ = waitForSelection(finalSelection, on: fresh)
                }
                if waitForValue(replacement.newText, on: fresh) {
                    commitBaseline(text: replacement.newText, selection: finalSelection, fieldID: live.fieldID)
                    return true
                }
                restoreExpectedSelectionAndRefresh(replacement.expectedSelection, on: fresh)
                return false
            }
        }

        // Step B: replace only the verified target sentence.
        if selectVerifiedRange(
            plan.sentenceRange,
            expectedSubstring: plan.oldSentence,
            in: replacement.expectedText,
            delta: &selectionDelta,
            on: fresh
        ) {
            let pureAXSucceeded =
                ax.setSelectedText(plan.newSentence, on: fresh)
                && waitForValue(replacement.newText, on: fresh)
            if !pureAXSucceeded {
                guard
                    attemptMenuFallback(
                        replacementText: plan.newSentence,
                        expectedValue: replacement.newText,
                        snapshot: &pasteboardSnapshot,
                        writtenChangeCount: &writtenChangeCount,
                        on: fresh
                    )
                else {
                    restoreExpectedSelectionAndRefresh(replacement.expectedSelection, on: fresh)
                    return false
                }
            }
            let finalSelection = offsetSelection(plan.selection, by: selectionDelta)
            if ax.setSelectedRange(finalSelection, on: fresh) {
                _ = waitForSelection(finalSelection, on: fresh)
            }
            commitBaseline(text: replacement.newText, selection: finalSelection, fieldID: live.fieldID)
            return true
        }

        // Step C: whole-field replacement is accepted only when the field reads
        // back the replacement verbatim. Plain multiline <textarea>s succeed;
        // editors that collapse blank lines fail read-back and get restored.
        let didSetValue = ax.setValue(replacement.newText, on: fresh)
        if didSetValue, waitForValue(replacement.newText, on: fresh) {
            let finalSelection = offsetSelection(plan.selection, by: selectionDelta)
            if ax.setSelectedRange(finalSelection, on: fresh) {
                _ = waitForSelection(finalSelection, on: fresh)
            }
            commitBaseline(text: replacement.newText, selection: finalSelection, fieldID: live.fieldID)
            return true
        }
        if didSetValue, ax.readValue(of: fresh) != replacement.newText {
            _ = ax.setValue(replacement.expectedText, on: fresh)
            _ = waitForValue(replacement.expectedText, on: fresh)
        }
        restoreExpectedSelectionAndRefresh(replacement.expectedSelection, on: fresh)
        return false
    }

    /// Runs a scoped Edit menu fallback only after a verified selection and a pure AX write left the field unchanged.
    private func attemptMenuFallback(
        replacementText: String,
        expectedValue: String,
        snapshot: inout PasteboardSnapshot?,
        writtenChangeCount: inout Int?,
        on element: any AXElementToken
    ) -> Bool {
        if replacementText.isEmpty {
            guard ax.performDeleteMenuAction(for: observedPID) else { return false }
            return waitForValue(
                expectedValue,
                on: element,
                maxAttempts: ax.pasteSettleMaxAttempts
            )
        }
        if snapshot == nil {
            snapshot = pasteboard.snapshot()
        }
        writtenChangeCount = pasteboard.writeTransientString(replacementText)
        guard ax.performPasteMenuAction(for: observedPID) else { return false }
        return waitForValue(
            expectedValue,
            on: element,
            maxAttempts: ax.pasteSettleMaxAttempts
        )
    }

    private func selectVerifiedRange(
        _ range: NSRange,
        expectedSubstring: String,
        in expectedFieldText: String,
        delta: inout Int?,
        on element: any AXElementToken
    ) -> Bool {
        guard range.location >= 0, range.length >= 0 else { return false }
        let expectedLength = (expectedFieldText as NSString).length
        if range.length == 0 {
            guard range.location <= expectedLength else { return false }
            if delta == nil {
                if expectedLength == 0 {
                    delta = 0
                } else {
                    let anchorRange: NSRange
                    if range.location < expectedLength {
                        let anchorLength = min(8, expectedLength - range.location)
                        anchorRange = NSRange(location: range.location, length: anchorLength)
                    } else {
                        let anchorLocation = expectedLength > 1 ? max(1, expectedLength - 8) : 0
                        anchorRange = NSRange(
                            location: anchorLocation,
                            length: expectedLength - anchorLocation
                        )
                    }
                    let anchorText = (expectedFieldText as NSString).substring(with: anchorRange)
                    guard
                        selectVerifiedRange(
                            anchorRange,
                            expectedSubstring: anchorText,
                            in: expectedFieldText,
                            delta: &delta,
                            on: element
                        )
                    else {
                        return false
                    }
                }
            }
            let rawLocation = range.location + (delta ?? 0)
            guard rawLocation >= 0 else { return false }
            let adjusted = offsetSelection(range, by: delta)
            guard ax.setSelectedRange(adjusted, on: element) else { return false }
            return waitForSelection(adjusted, on: element)
        }

        let candidateLocation = max(0, range.location + (delta ?? 0))
        let candidate = NSRange(location: candidateLocation, length: range.length)
        guard ax.setSelectedRange(candidate, on: element), waitForSelection(candidate, on: element) else {
            return false
        }
        guard let actual = ax.readSelectedText(of: element) else {
            return true
        }
        if actual == expectedSubstring {
            return true
        }
        guard delta == nil else { return false }

        var candidateDeltas: [Int] = []
        if let foundLocation = nearestOccurrence(of: actual, in: expectedFieldText, near: range.location) {
            let inferredDelta = range.location - foundLocation
            candidateDeltas.append(inferredDelta)
            for offset in [-1, 1, -2, 2] {
                let candidateDelta = inferredDelta + offset
                if !candidateDeltas.contains(candidateDelta) {
                    candidateDeltas.append(candidateDelta)
                }
            }
        } else {
            candidateDeltas = [-1, 1, -2, 2]
        }

        for candidateDelta in candidateDeltas {
            let location = range.location + candidateDelta
            guard location >= 0 else { continue }
            let adjusted = NSRange(location: location, length: range.length)
            if adjusted == candidate { continue }
            guard ax.setSelectedRange(adjusted, on: element), waitForSelection(adjusted, on: element) else {
                continue
            }
            guard let selected = ax.readSelectedText(of: element) else { continue }
            if selected == expectedSubstring {
                delta = candidateDelta
                return true
            }
        }
        return false
    }

    private func nearestOccurrence(of needle: String, in haystack: String, near location: Int) -> Int? {
        guard !needle.isEmpty else { return nil }
        let text = haystack as NSString
        let needleLength = (needle as NSString).length
        let windowRadius = 64
        let start = max(0, location - windowRadius)
        let end = min(text.length, location + needleLength + windowRadius)
        guard start < end else { return nil }
        let window = NSRange(location: start, length: end - start)
        var search = window
        var bestLocation: Int?
        var bestDistance = Int.max
        while search.length > 0 {
            let found = text.range(of: needle, options: [], range: search)
            if found.location == NSNotFound { break }
            let distance = abs(found.location - location)
            if distance < bestDistance {
                bestDistance = distance
                bestLocation = found.location
            }
            let nextLocation = found.location + 1
            if nextLocation >= NSMaxRange(window) { break }
            search = NSRange(location: nextLocation, length: NSMaxRange(window) - nextLocation)
        }
        return bestLocation
    }

    private func offsetSelection(_ range: NSRange, by delta: Int?) -> NSRange {
        NSRange(location: max(0, range.location + (delta ?? 0)), length: range.length)
    }

    private func restoreExpectedSelectionAndRefresh(_ selection: NSRange, on element: any AXElementToken) {
        _ = ax.setSelectedRange(selection, on: element)
        _ = waitForSelection(selection, on: element)
        refreshBaselineWithoutEmit(element: element)
    }

    private func waitForSelection(_ expected: NSRange, on element: any AXElementToken) -> Bool {
        waitForSettle(attempts: ax.settleMaxAttempts, interval: ax.settlePollInterval) {
            ax.readSelection(of: element) == expected
        }
    }

    private func waitForValue(_ expected: String, on element: any AXElementToken) -> Bool {
        waitForSettle(attempts: ax.settleMaxAttempts, interval: ax.settlePollInterval) {
            ax.readValue(of: element) == expected
        }
    }

    private func waitForValue(
        _ expected: String,
        on element: any AXElementToken,
        maxAttempts: Int
    ) -> Bool {
        waitForSettle(attempts: maxAttempts, interval: ax.settlePollInterval) {
            ax.readValue(of: element) == expected
        }
    }

    private func waitForSettle(
        attempts: Int,
        interval: TimeInterval,
        _ condition: () -> Bool
    ) -> Bool {
        let totalAttempts = max(1, attempts)
        let pollInterval = max(0, interval)
        for attempt in 0..<totalAttempts {
            if condition() { return true }
            if attempt + 1 < totalAttempts, pollInterval > 0 {
                Thread.sleep(forTimeInterval: pollInterval)
            }
        }
        return false
    }

    private func validatedSelectiveEdits(
        _ edits: [SelectiveEdit],
        plan: ReplacementPlan,
        fieldLength: Int
    ) -> [ValidatedSelectiveEdit]? {
        guard !edits.isEmpty else { return nil }
        let sentence = plan.oldSentence as NSString
        let sorted = edits.sorted {
            if $0.location != $1.location { return $0.location < $1.location }
            if $0.length != $1.length { return $0.length < $1.length }
            return $0.id < $1.id
        }
        var lastEnd = 0
        var validated: [ValidatedSelectiveEdit] = []
        for edit in sorted {
            let range = edit.originalRange
            guard range.location >= 0, range.length >= 0,
                range.location <= sentence.length,
                range.length <= sentence.length - range.location,
                range.location >= lastEnd
            else {
                return nil
            }
            guard sentence.substring(with: range) == edit.originalText else { return nil }
            let fieldLocation = plan.sentenceRange.location + range.location
            guard fieldLocation >= 0,
                fieldLocation <= fieldLength,
                range.length <= fieldLength - fieldLocation
            else {
                return nil
            }
            lastEnd = range.location + range.length
            validated.append(
                ValidatedSelectiveEdit(
                    fieldRange: NSRange(location: fieldLocation, length: range.length),
                    originalText: edit.originalText,
                    replacement: edit.replacement
                )
            )
        }
        guard TextDiff.apply(edits: sorted, to: plan.oldSentence) == plan.newSentence else { return nil }
        return validated
    }

    /// Replaces the focused field when the expected text and selection are the last observed ones.
    public func replaceFocusedText(with newText: String, selection: NSRange) -> Bool {
        guard isRunning, observedPID != 0, let expectedText = lastValue,
            let expectedSelection = lastSelection, let fieldID = lastFieldID
        else {
            return false
        }
        let oldChanged = SentenceSegmenter.changedRangeInOriginal(from: expectedText, to: newText)
        let excerpt = SentenceSegmenter.excerpt(
            in: expectedText,
            around: expectedSelection,
            changedRange: oldChanged
        )
        let replacement = TextReplacement(
            fieldID: fieldID,
            appBundleID: attachedBundleID,
            expectedText: expectedText,
            expectedSelection: expectedSelection,
            expectedSentence: excerpt.text,
            sentenceRange: excerpt.range,
            newText: newText,
            selection: selection
        )
        return replaceFocusedText(replacement)
    }

    private func makeReplacementPlan(_ replacement: TextReplacement) -> ReplacementPlan? {
        let expected = replacement.expectedText as NSString
        let new = replacement.newText as NSString
        let sentenceRange: NSRange
        if let provided = replacement.sentenceRange {
            guard isValidRange(provided, in: expected.length) else { return nil }
            sentenceRange = provided
        } else {
            let changed = SentenceSegmenter.changedRangeInOriginal(
                from: replacement.expectedText,
                to: replacement.newText
            )
            sentenceRange = SentenceSegmenter.sentenceRange(
                in: replacement.expectedText,
                around: changed,
                changedRange: changed
            )
        }
        let oldSentence = expected.substring(with: sentenceRange)
        if let expectedSentence = replacement.expectedSentence, oldSentence != expectedSentence {
            return nil
        }
        let prefixLength = sentenceRange.location
        let suffixLength = expected.length - sentenceRange.location - sentenceRange.length
        guard new.length >= prefixLength + suffixLength else { return nil }
        let prefix = expected.substring(to: prefixLength)
        let suffix = expected.substring(from: expected.length - suffixLength)
        guard new.substring(to: prefixLength) == prefix else { return nil }
        guard new.substring(from: new.length - suffixLength) == suffix else { return nil }
        let newSentenceLength = new.length - prefixLength - suffixLength
        let newSentence = new.substring(
            with: NSRange(location: sentenceRange.location, length: newSentenceLength)
        )
        guard isValidRange(replacement.selection, in: new.length) else { return nil }
        return ReplacementPlan(
            sentenceRange: sentenceRange,
            oldSentence: oldSentence,
            newSentence: newSentence,
            selection: replacement.selection
        )
    }

    private func commitBaseline(text: String, selection: NSRange, fieldID: String) {
        lastValue = text
        lastSelection = selection
        lastFieldID = fieldID
        activeSentenceRange = nil
        hasActiveField = true
    }

    private func refreshBaselineWithoutEmit(element: any AXElementToken) {
        guard let snapshot = makeAllowedSnapshot(for: element) else { return }
        lastValue = snapshot.text
        lastSelection = snapshot.selection
        lastFieldID = snapshot.fieldID
        activeSentenceRange = nil
        hasActiveField = true
    }

    private func isValidRange(_ range: NSRange, in length: Int) -> Bool {
        guard range.location != NSNotFound, range.location >= 0, range.length >= 0 else { return false }
        return range.location <= length && range.length <= length - range.location
    }

    private func isValidRect(_ rect: CGRect) -> Bool {
        guard rect.origin.x.isFinite, rect.origin.y.isFinite,
            rect.size.width.isFinite, rect.size.height.isFinite,
            rect.size.height > 0
        else {
            return false
        }
        return rect.size.width >= 0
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

    public func captureCurrentSnapshot() -> FieldSnapshot? {
        watcher.captureCurrentFocusedSnapshot()
    }

    @discardableResult
    public func replaceText(with newText: String, selection: NSRange) -> Bool {
        watcher.replaceFocusedText(with: newText, selection: selection)
    }

    @discardableResult
    public func replaceText(_ replacement: TextReplacement) -> Bool {
        watcher.replaceFocusedText(replacement)
    }
}
