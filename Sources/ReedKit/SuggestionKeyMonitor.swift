import AppKit
import Carbon
import ReedCore

public enum SuggestionKeyAction: Equatable, Hashable, Sendable {
    case apply
    case dismiss
    case toggleReveal
    case ignore
}

/// Pure key routing for Tab, Esc, and Option+C. It only reads key codes and modifier flags, never characters.
public enum SuggestionKeyRouter {
    public static let tabKeyCode: UInt16 = 48
    public static let escapeKeyCode: UInt16 = 53
    public static let revealKeyCode: UInt16 = UInt16(kVK_ANSI_C)

    public static func action(
        keyCode: UInt16,
        modifiers: NSEvent.ModifierFlags,
        phase: WatcherPhase,
        canApply: Bool = true
    ) -> SuggestionKeyAction {
        let relevant = modifiers.intersection([.command, .option, .control, .shift])
        if relevant == [.option] {
            if case .suggesting = phase, keyCode == revealKeyCode {
                return .toggleReveal
            }
            return .ignore
        }
        guard relevant.isEmpty else { return .ignore }
        switch phase {
        case .suggesting:
            if keyCode == escapeKeyCode { return .dismiss }
            if keyCode == tabKeyCode { return canApply ? .apply : .ignore }
            return .ignore
        case .error:
            if keyCode == escapeKeyCode { return .dismiss }
            return .ignore
        case .idle, .debouncing, .checking:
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
    static let toggleReveal = SuggestionHotKey(
        keyCode: UInt32(kVK_ANSI_C),
        modifiers: UInt32(optionKey),
        id: SuggestionHotKeyID(signature: signature, id: 3)
    )

    let keyCode: UInt32
    let modifiers: UInt32
    let id: SuggestionHotKeyID
}

/// Scopes Option+C to ready suggestions and Tab/Esc to a visible actionable card.
public enum SuggestionKeyScope {
    public static func actions(
        cardVisible: Bool,
        phase: WatcherPhase,
        canApply: Bool
    ) -> Set<SuggestionKeyAction> {
        switch phase {
        case .suggesting:
            guard cardVisible else { return [.toggleReveal] }
            return canApply ? [.toggleReveal, .apply, .dismiss] : [.toggleReveal, .dismiss]
        case .error:
            return cardVisible ? [.dismiss] : []
        case .idle, .debouncing, .checking:
            return []
        }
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
            OptionBits(kEventHotKeyExclusive),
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

/// Registers Option+C only while a suggestion is ready, and plain Tab/Esc only while the card is visible.
/// Any unavailable handler or registration rolls back to clickable card controls.
@MainActor
public final class SuggestionKeyMonitor {
    private static let registrationOrder: [SuggestionKeyAction] = [.toggleReveal, .apply, .dismiss]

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
        let desired = desiredActions()
        guard !desired.isEmpty else {
            stop()
            return
        }
        if isMonitoring, Set(tokens.keys) == desired { return }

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
        if action != .toggleReveal, !cardVisibleProvider() {
            stop()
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
        case .toggleReveal:
            keyCode = SuggestionKeyRouter.revealKeyCode
            modifiers = [.option]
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
        let handler = actionHandler
        if routed == .toggleReveal {
            handler(routed)
            start()
        } else {
            stop()
            handler(routed)
        }
        return true
    }

    private static func hotKey(for action: SuggestionKeyAction) -> SuggestionHotKey? {
        switch action {
        case .apply:
            return .tab
        case .dismiss:
            return .escape
        case .toggleReveal:
            return .toggleReveal
        case .ignore:
            return nil
        }
    }

    private static func action(for id: SuggestionHotKeyID) -> SuggestionKeyAction? {
        if id == SuggestionHotKey.tab.id { return .apply }
        if id == SuggestionHotKey.escape.id { return .dismiss }
        if id == SuggestionHotKey.toggleReveal.id { return .toggleReveal }
        return nil
    }
}
