import AppKit
import ReedCore

public enum SuggestionKeyAction: Equatable, Sendable {
    case apply
    case dismiss
    case ignore
}

/// Pure key routing for Tab and Esc. It only reads key codes and modifier flags, never characters.
public enum SuggestionKeyRouter {
    public static let tabKeyCode: UInt16 = 48
    public static let escapeKeyCode: UInt16 = 53

    public static func action(
        keyCode: UInt16,
        modifiers: NSEvent.ModifierFlags,
        phase: WatcherPhase,
        canApply: Bool = true
    ) -> SuggestionKeyAction {
        let relevant = modifiers.intersection([.command, .option, .control, .shift])
        guard relevant.isEmpty else { return .ignore }
        switch phase {
        case .suggesting:
            guard canApply else { return .ignore }
            if keyCode == tabKeyCode { return .apply }
            if keyCode == escapeKeyCode { return .dismiss }
            return .ignore
        case .error:
            if keyCode == escapeKeyCode { return .dismiss }
            return .ignore
        case .idle, .debouncing, .checking:
            return .ignore
        }
    }
}

/// Scopes keyboard handling to a visible card with an actionable suggestion.
public enum SuggestionKeyScope {
    public static func isActive(cardVisible: Bool, phase: WatcherPhase, canApply: Bool) -> Bool {
        guard cardVisible else { return false }
        switch phase {
        case .suggesting:
            return canApply
        case .error:
            return true
        case .idle, .debouncing, .checking:
            return false
        }
    }
}

/// Local event monitor scoped to an active suggestion.
/// It installs only a suppressible local monitor while active. When local monitoring is unavailable
/// (for example while another app owns keyboard focus), the card remains click-only.
/// It stores nothing, inspects no characters, and only handles plain Tab/Esc.
@MainActor
public final class SuggestionKeyMonitor {
    public typealias LocalMonitorInstaller = (@escaping (NSEvent) -> NSEvent?) -> Any?
    public typealias LocalMonitorRemover = (Any) -> Void

    private let phaseProvider: () -> WatcherPhase
    private let canApplyProvider: () -> Bool
    private let actionHandler: (SuggestionKeyAction) -> Void
    private let installLocalMonitor: LocalMonitorInstaller
    private let removeLocalMonitor: LocalMonitorRemover
    private var localMonitorToken: Any?
    public private(set) var isMonitoring = false

    public init(
        phaseProvider: @escaping () -> WatcherPhase,
        canApplyProvider: @escaping () -> Bool = { true },
        actionHandler: @escaping (SuggestionKeyAction) -> Void,
        installLocalMonitor: @escaping LocalMonitorInstaller = { handler in
            NSEvent.addLocalMonitorForEvents(matching: [.keyDown], handler: handler)
        },
        removeLocalMonitor: @escaping LocalMonitorRemover = { token in
            NSEvent.removeMonitor(token)
        }
    ) {
        self.phaseProvider = phaseProvider
        self.canApplyProvider = canApplyProvider
        self.actionHandler = actionHandler
        self.installLocalMonitor = installLocalMonitor
        self.removeLocalMonitor = removeLocalMonitor
    }

    public func start() {
        guard !isMonitoring else { return }
        guard hasActionableScope() else { return }
        let token = installLocalMonitor { [weak self] event in
            guard let self else { return event }
            return self.handleLocalEvent(event)
        }
        guard let token else {
            isMonitoring = false
            return
        }
        localMonitorToken = token
        isMonitoring = true
    }

    public func stop() {
        if let localMonitorToken {
            removeLocalMonitor(localMonitorToken)
        }
        localMonitorToken = nil
        isMonitoring = false
    }

    private func hasActionableScope() -> Bool {
        switch phaseProvider() {
        case .suggesting:
            return canApplyProvider()
        case .error:
            return true
        case .idle, .debouncing, .checking:
            return false
        }
    }

    func handleLocalEvent(_ event: NSEvent) -> NSEvent? {
        let action = SuggestionKeyRouter.action(
            keyCode: event.keyCode,
            modifiers: event.modifierFlags,
            phase: phaseProvider(),
            canApply: canApplyProvider()
        )
        guard action != .ignore else { return event }
        actionHandler(action)
        return nil
    }
}
