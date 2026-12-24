import Foundation

/// Presentation rules for the Accessibility permission panel in Settings.
/// Trust always comes from `AppModel.accessibilityTrusted`, which re-reads
/// `AXIsProcessTrusted()`; once granted, approval actions are redundant.
public struct AccessibilityPermissionState: Equatable, Sendable {
    public let isTrusted: Bool

    public init(isTrusted: Bool) {
        self.isTrusted = isTrusted
    }

    public var title: String {
        isTrusted ? "Accessibility access granted" : "Accessibility access needed"
    }

    public var symbolName: String {
        isTrusted ? "checkmark.shield.fill" : "exclamationmark.shield.fill"
    }

    public var detail: String {
        "Watches editable fields and applies accepted replacements."
    }

    public var showsRequestAction: Bool {
        !isTrusted
    }

    public var showsSystemSettingsAction: Bool {
        !isTrusted
    }

    public var recoveryHint: String? {
        guard !isTrusted else { return nil }
        return
            "Already enabled? Select Refine Reed in Accessibility, click − to remove the old entry, "
            + "then click + to re-add it. Quit and reopen Refine Reed if it still shows needed."
    }
}
