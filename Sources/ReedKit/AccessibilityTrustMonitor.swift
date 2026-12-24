import Foundation

/// Derives Accessibility trust from the live `AXIsProcessTrusted()` check.
/// Polling and app activation both call `refresh()`, and callbacks always carry
/// the real value so the UI never keeps an optimistic grant. macOS can keep an
/// in-process denial cached after a System Settings grant; the Settings recovery
/// hint covers that stale case without faking trust.
@MainActor
public final class AccessibilityTrustMonitor {
    public private(set) var isTrusted: Bool

    private let trustProvider: () -> Bool
    private let onRefresh: (Bool) -> Void
    private let onTrustChanged: (Bool) -> Void
    private let onStatusChange: () -> Void

    public init(
        trustProvider: @escaping () -> Bool = { AccessibilityWatcher.isAccessibilityTrusted },
        onRefresh: @escaping (Bool) -> Void = { _ in },
        onTrustChanged: @escaping (Bool) -> Void = { _ in },
        onStatusChange: @escaping () -> Void = {}
    ) {
        self.trustProvider = trustProvider
        self.onRefresh = onRefresh
        self.onTrustChanged = onTrustChanged
        self.onStatusChange = onStatusChange
        self.isTrusted = trustProvider()
    }

    /// Re-reads real Accessibility trust. Returns true when it changed.
    @discardableResult
    public func refresh() -> Bool {
        let trusted = trustProvider()
        let changed = trusted != isTrusted
        isTrusted = trusted
        onRefresh(trusted)
        if changed {
            onTrustChanged(trusted)
            onStatusChange()
        }
        return changed
    }
}
