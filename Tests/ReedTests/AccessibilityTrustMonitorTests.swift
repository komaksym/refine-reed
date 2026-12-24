import Testing

@testable import ReedKit

@Suite("Accessibility trust refresh, activation and polling")
@MainActor
struct AccessibilityTrustMonitorTests {
    @Test("Polling re-reads live trust and only signals real transitions")
    func refreshTracksTransitions() {
        var trusted = false
        var refreshes: [Bool] = []
        var changes: [Bool] = []
        var statusChanges = 0
        let monitor = AccessibilityTrustMonitor(
            trustProvider: { trusted },
            onRefresh: { refreshes.append($0) },
            onTrustChanged: { changes.append($0) },
            onStatusChange: { statusChanges += 1 }
        )

        #expect(!monitor.isTrusted)
        #expect(refreshes.isEmpty)

        #expect(!monitor.refresh())
        #expect(!monitor.isTrusted)
        #expect(refreshes == [false])
        #expect(changes.isEmpty)
        #expect(statusChanges == 0)

        trusted = true
        #expect(!monitor.isTrusted)
        #expect(monitor.refresh())
        #expect(monitor.isTrusted)
        #expect(refreshes == [false, true])
        #expect(changes == [true])
        #expect(statusChanges == 1)

        #expect(!monitor.refresh())
        #expect(refreshes == [false, true, true])
        #expect(changes == [true])
        #expect(statusChanges == 1)

        trusted = false
        #expect(monitor.refresh())
        #expect(!monitor.isTrusted)
        #expect(changes == [true, false])
        #expect(statusChanges == 2)

        trusted = true
        #expect(monitor.refresh())
        #expect(monitor.isTrusted)
        #expect(changes == [true, false, true])
        #expect(statusChanges == 3)
    }

    @Test("Initial trust and repeated refresh mirror the real provider")
    func initialTrustIsLive() {
        var trusted = true
        let monitor = AccessibilityTrustMonitor(trustProvider: { trusted })
        #expect(monitor.isTrusted)

        trusted = false
        #expect(monitor.refresh())
        #expect(!monitor.isTrusted)
    }
}
