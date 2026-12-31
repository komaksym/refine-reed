import AppKit
import Carbon
import ReedCore

public enum SuggestionKeyAction: Equatable, Hashable, Sendable {
    case apply
    case dismiss
    case triggerCheck
    case ignore
}

/// Pure key routing for Tab, Esc, and Control+Shift+Space. It only reads key codes and modifier flags, never characters.
public enum SuggestionKeyRouter {
    public static let tabKeyCode: UInt16 = 48
    public static let escapeKeyCode: UInt16 = 53
    public static let triggerKeyCode: UInt16 = UInt16(kVK_Space)
    public static let triggerModifiers: NSEvent.ModifierFlags = [.control, .shift]

    public static func action(
        keyCode: UInt16,
        modifiers: NSEvent.ModifierFlags,
        phase: WatcherPhase,
        canApply: Bool = true
    ) -> SuggestionKeyAction {
        let relevant = modifiers.intersection([.command, .option, .control, .shift])
        if keyCode == triggerKeyCode, relevant == triggerModifiers {
            return .triggerCheck
        }
        guard relevant.isEmpty else { return .ignore }
        switch phase {
        case .suggesting:
            if keyCode == escapeKeyCode { return .dismiss }
            if keyCode == tabKeyCode { return canApply ? .apply : .ignore }
            return .ignore
        case .notice, .checking, .clean, .error:
            if keyCode == escapeKeyCode { return .dismiss }
            return .ignore
        case .idle:
            return .ignore
        }
    }
}

struct SuggestionHotKeyID: Equatable, Hashable, Sendable {
    let signature: UInt32
    let id: UInt32
}

struct SuggestionHotKey: Equatable, Sendable {
    static let signature: UInt32 = 0x5246_4B54
    static let tab = SuggestionHotKey(
        keyCode: 48,
        modifiers: 0,
        id: SuggestionHotKeyID(signature: signature, id: 1)
    )
    static let escape = SuggestionHotKey(
        keyCode: 53,
        modifiers: 0,
        id: SuggestionHotKeyID(signature: signature, id: 2)
    )
    static let triggerCheck = SuggestionHotKey(
        keyCode: UInt32(kVK_Space),
        modifiers: UInt32(controlKey | shiftKey),
        id: SuggestionHotKeyID(signature: signature, id: 3)
    )

    let keyCode: UInt32
    let modifiers: UInt32
    let id: SuggestionHotKeyID
}

/// Control+Shift+Space stays registered for the app lifetime.
/// Tab and Esc are scoped to a visible actionable card.
public enum SuggestionKeyScope {
    public static func actions(
        cardVisible: Bool,
        phase: WatcherPhase,
        canApply: Bool
    ) -> Set<SuggestionKeyAction> {
        var actions: Set<SuggestionKeyAction> = [.triggerCheck]
        guard cardVisible else { return actions }
        switch phase {
        case .suggesting:
            actions.insert(.dismiss)
            if canApply { actions.insert(.apply) }
        case .notice, .checking, .clean, .error:
            actions.insert(.dismiss)
        case .idle:
            break
        }
        return actions
    }

    public static func isActive(cardVisible: Bool, phase: WatcherPhase, canApply: Bool) -> Bool {
        !actions(cardVisible: cardVisible, phase: phase, canApply: canApply).isEmpty
    }
}

@MainActor
protocol SuggestionHotKeyDriver: AnyObject {
    func installHandler(_ handler: @escaping (SuggestionHotKeyID) -> Bool) -> Bool
    func register(_ hotKey: SuggestionHotKey) -> AnyObject?
    func unregister(_ token: AnyObject)
    func removeHandler()
}

private final class CarbonHotKeyToken {
    let reference: EventHotKeyRef

    init(_ reference: EventHotKeyRef) {
        self.reference = reference
    }
}

private func reedSuggestionHotKeyHandler(
    _ callRef: EventHandlerCallRef?,
    _ event: EventRef?,
    _ userData: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let event, let userData else { return OSStatus(eventNotHandledErr) }
    var hotKeyID = EventHotKeyID()
    let status = GetEventParameter(
        event,
        EventParamName(kEventParamDirectObject),
        EventParamType(typeEventHotKeyID),
        nil,
        MemoryLayout<EventHotKeyID>.size,
        nil,
        &hotKeyID
    )
    guard status == noErr else { return OSStatus(eventNotHandledErr) }
    let driver = Unmanaged<CarbonSuggestionHotKeyDriver>.fromOpaque(userData).takeUnretainedValue()
    let id = SuggestionHotKeyID(signature: hotKeyID.signature, id: hotKeyID.id)
    return MainActor.assumeIsolated {
        driver.handle(id) ? noErr : OSStatus(eventNotHandledErr)
    }
}

@MainActor
private final class CarbonSuggestionHotKeyDriver: SuggestionHotKeyDriver {
    private var handlerRef: EventHandlerRef?
    private var handler: ((SuggestionHotKeyID) -> Bool)?

    func installHandler(_ handler: @escaping (SuggestionHotKeyID) -> Bool) -> Bool {
        guard handlerRef == nil else { return false }
        self.handler = handler
        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        var ref: EventHandlerRef?
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            reedSuggestionHotKeyHandler,
            1,
            &eventSpec,
            Unmanaged.passUnretained(self).toOpaque(),
            &ref
        )
        guard status == noErr, let ref else {
            self.handler = nil
            return false
        }
        handlerRef = ref
        return true
    }

    func register(_ hotKey: SuggestionHotKey) -> AnyObject? {
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            hotKey.keyCode,
            hotKey.modifiers,
            EventHotKeyID(signature: hotKey.id.signature, id: hotKey.id.id),
            GetApplicationEventTarget(),
            OptionBits(0),
            &ref
        )
        guard status == noErr, let ref else { return nil }
        return CarbonHotKeyToken(ref)
    }

    func unregister(_ token: AnyObject) {
        guard let token = token as? CarbonHotKeyToken else { return }
        _ = UnregisterEventHotKey(token.reference)
    }

    func removeHandler() {
        guard let handlerRef else { return }
        _ = RemoveEventHandler(handlerRef)
        self.handlerRef = nil
        handler = nil
    }

    func handle(_ id: SuggestionHotKeyID) -> Bool {
        handler?(id) ?? false
    }
}

/// Keeps Control+Shift+Space registered for the app lifetime and scopes Tab/Esc to a visible card.
/// Any unavailable handler or registration rolls back to clickable card controls until retried.
@MainActor
public final class SuggestionKeyMonitor {
    private static let registrationOrder: [SuggestionKeyAction] = [.triggerCheck, .apply, .dismiss]

    private let cardVisibleProvider: () -> Bool
    private let phaseProvider: () -> WatcherPhase
    private let canApplyProvider: () -> Bool
    private let actionHandler: (SuggestionKeyAction) -> Void
    private let driver: any SuggestionHotKeyDriver
    private var tokens: [SuggestionKeyAction: AnyObject] = [:]
    private var handlerInstalled = false
    public private(set) var isMonitoring = false

    public init(
        cardVisibleProvider: @escaping () -> Bool = { true },
        phaseProvider: @escaping () -> WatcherPhase,
        canApplyProvider: @escaping () -> Bool = { true },
        actionHandler: @escaping (SuggestionKeyAction) -> Void
    ) {
        self.cardVisibleProvider = cardVisibleProvider
        self.phaseProvider = phaseProvider
        self.canApplyProvider = canApplyProvider
        self.actionHandler = actionHandler
        self.driver = CarbonSuggestionHotKeyDriver()
    }

    init(
        cardVisibleProvider: @escaping () -> Bool = { true },
        phaseProvider: @escaping () -> WatcherPhase,
        canApplyProvider: @escaping () -> Bool = { true },
        actionHandler: @escaping (SuggestionKeyAction) -> Void,
        driver: any SuggestionHotKeyDriver
    ) {
        self.cardVisibleProvider = cardVisibleProvider
        self.phaseProvider = phaseProvider
        self.canApplyProvider = canApplyProvider
        self.actionHandler = actionHandler
        self.driver = driver
    }

    public func start() {
        if !handlerInstalled {
            let installed = driver.installHandler { [weak self] id in
                self?.handleHotKey(id) ?? false
            }
            guard installed else {
                stop()
                return
            }
            handlerInstalled = true
        }

        let desired = desiredActions()
        for action in Set(tokens.keys).subtracting(desired) {
            if let token = tokens.removeValue(forKey: action) {
                driver.unregister(token)
            }
        }

        for action in Self.registrationOrder where desired.contains(action) && tokens[action] == nil {
            guard let hotKey = Self.hotKey(for: action), let token = driver.register(hotKey) else {
                stop()
                return
            }
            tokens[action] = token
        }
        isMonitoring = !tokens.isEmpty
    }

    public func stop() {
        for action in Self.registrationOrder {
            if let token = tokens.removeValue(forKey: action) {
                driver.unregister(token)
            }
        }
        tokens.removeAll()
        if handlerInstalled {
            driver.removeHandler()
            handlerInstalled = false
        }
        isMonitoring = false
    }

    private func desiredActions() -> Set<SuggestionKeyAction> {
        SuggestionKeyScope.actions(
            cardVisible: cardVisibleProvider(),
            phase: phaseProvider(),
            canApply: canApplyProvider()
        )
    }

    private func handleHotKey(_ id: SuggestionHotKeyID) -> Bool {
        guard isMonitoring, let action = Self.action(for: id), tokens[action] != nil else { return false }
        if action != .triggerCheck, !cardVisibleProvider() {
            start()
            return false
        }
        let keyCode: UInt16
        let modifiers: NSEvent.ModifierFlags
        switch action {
        case .apply:
            keyCode = SuggestionKeyRouter.tabKeyCode
            modifiers = []
        case .dismiss:
            keyCode = SuggestionKeyRouter.escapeKeyCode
            modifiers = []
        case .triggerCheck:
            keyCode = SuggestionKeyRouter.triggerKeyCode
            modifiers = SuggestionKeyRouter.triggerModifiers
        case .ignore:
            return false
        }
        let routed = SuggestionKeyRouter.action(
            keyCode: keyCode,
            modifiers: modifiers,
            phase: phaseProvider(),
            canApply: canApplyProvider()
        )
        guard routed == action else {
            start()
            return true
        }
        actionHandler(routed)
        start()
        return true
    }

    private static func hotKey(for action: SuggestionKeyAction) -> SuggestionHotKey? {
        switch action {
        case .apply:
            return .tab
        case .dismiss:
            return .escape
        case .triggerCheck:
            return .triggerCheck
        case .ignore:
            return nil
        }
    }

    private static func action(for id: SuggestionHotKeyID) -> SuggestionKeyAction? {
        if id == SuggestionHotKey.tab.id { return .apply }
        if id == SuggestionHotKey.escape.id { return .dismiss }
        if id == SuggestionHotKey.triggerCheck.id { return .triggerCheck }
        return nil
    }
}
