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
        phase: WatcherPhase
    ) -> SuggestionKeyAction {
        let relevant = modifiers.intersection([.command, .option, .control, .shift])
        guard relevant.isEmpty else { return .ignore }
        switch phase {
        case .suggesting:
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

/// Global/local key monitor that inspects only key codes 48 and 53 while a card is visible.
/// It stores nothing, inspects no characters, and is active only for Tab/Esc handling.
@MainActor
public final class SuggestionKeyMonitor {
    private let phaseProvider: () -> WatcherPhase
    private let actionHandler: (SuggestionKeyAction) -> Void
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var isStarted = false

    public init(
        phaseProvider: @escaping () -> WatcherPhase,
        actionHandler: @escaping (SuggestionKeyAction) -> Void
    ) {
        self.phaseProvider = phaseProvider
        self.actionHandler = actionHandler
    }

    public func start() {
        guard !isStarted else { return }
        isStarted = true
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self else { return }
            let phase = self.phaseProvider()
            let action = SuggestionKeyRouter.action(
                keyCode: event.keyCode,
                modifiers: event.modifierFlags,
                phase: phase
            )
            guard action != .ignore else { return }
            DispatchQueue.main.async { [weak self] in
                self?.handle(action)
            }
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self else { return event }
            let action = SuggestionKeyRouter.action(
                keyCode: event.keyCode,
                modifiers: event.modifierFlags,
                phase: self.phaseProvider()
            )
            if action != .ignore {
                self.handle(action)
                return nil
            }
            return event
        }
    }

    public func stop() {
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        globalMonitor = nil
        localMonitor = nil
        isStarted = false
    }

    private func handle(_ action: SuggestionKeyAction) {
        actionHandler(action)
    }
}
