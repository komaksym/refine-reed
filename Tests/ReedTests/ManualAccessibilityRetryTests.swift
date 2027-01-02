import AppKit
import Foundation
import ReedCore
import Testing

@testable import ReedKit

@Suite("Manual Accessibility async focus retry")
struct ManualAccessibilityRetryTests {
    @Test("Excluded app never reads or enables AXManualAccessibility")
    func excludedAppNeverEnablesManualAccessibility() {
        let scheduler = FakeFocusRetryScheduler()
        let (watcher, workspace, ax, observation) = makeFakeWatcher(
            focusRetryMaxAttempts: 3,
            focusRetryDelay: 0.1,
            focusRetryScheduler: { delay, action in scheduler.schedule(delay: delay, action: action) }
        )
        let excludedApp = AXAppIdentity(pid: 4100, bundleID: "com.microsoft.VSCode")
        workspace.frontmost = excludedApp
        ax.manualAccessibilityByPID[excludedApp.pid] = false

        watcher.start()

        #expect(observation.attachedPID == nil)
        #expect(ax.focusedElementReadCalls.isEmpty)
        #expect(ax.manualAccessibilityReadCalls.isEmpty)
        #expect(ax.enableManualAccessibilityCalls.isEmpty)
        #expect(scheduler.pendingCount == 0)
    }

    @Test("Absent or already-enabled AXManualAccessibility is left untouched")
    func absentOrEnabledAttributeUntouched() {
        let scheduler = FakeFocusRetryScheduler()
        let (watcher, workspace, ax, _) = makeFakeWatcher(
            focusRetryMaxAttempts: 3,
            focusRetryDelay: 0.1,
            focusRetryScheduler: { delay, action in scheduler.schedule(delay: delay, action: action) }
        )
        let nativeApp = AXAppIdentity(pid: 4201, bundleID: "com.apple.TextEdit")
        let enabledApp = AXAppIdentity(pid: 4202, bundleID: "com.example.ElectronEnabled")
        ax.manualAccessibilityByPID[enabledApp.pid] = true

        workspace.frontmost = nativeApp
        watcher.start()

        #expect(ax.manualAccessibilityReadCalls == [nativeApp.pid])
        #expect(ax.enableManualAccessibilityCalls.isEmpty)
        #expect(scheduler.pendingCount == 0)

        workspace.activate(enabledApp)

        #expect(ax.manualAccessibilityReadCalls == [nativeApp.pid, enabledApp.pid])
        #expect(ax.enableManualAccessibilityCalls.isEmpty)
        #expect(scheduler.pendingCount == 0)
    }

    @Test("AXManualAccessibility is enabled at most once per process while it still reads false")
    func enabledAtMostOncePerProcessUntilTerminated() {
        let scheduler = FakeFocusRetryScheduler()
        let (watcher, workspace, ax, _) = makeFakeWatcher(
            focusRetryMaxAttempts: 3,
            focusRetryDelay: 0.1,
            focusRetryScheduler: { delay, action in scheduler.schedule(delay: delay, action: action) }
        )
        let electronApp = AXAppIdentity(pid: 4301, bundleID: "com.example.ElectronApp")
        let otherApp = AXAppIdentity(pid: 4302, bundleID: "com.apple.TextEdit")
        ax.manualAccessibilityByPID[electronApp.pid] = false
        ax.enableManualAccessibilityUpdatesState = false

        workspace.frontmost = electronApp
        watcher.start()

        #expect(ax.enableManualAccessibilityCalls == [electronApp.pid])
        #expect(scheduler.pendingCount == 1)
        let ran = scheduler.runAll()
        #expect(ran == 3)
        #expect(ax.enableManualAccessibilityCalls == [electronApp.pid])
        #expect(ax.focusedElementReadCalls.count == 4)

        // Switching away and back to the same running process does not re-enable.
        workspace.activate(otherApp)
        workspace.activate(electronApp)
        #expect(ax.enableManualAccessibilityCalls == [electronApp.pid])
        #expect(scheduler.pendingCount == 0)

        // Terminating clears the marker so a relaunched app reusing the same PID is enabled once.
        workspace.terminate(electronApp.pid)
        workspace.activate(electronApp)
        #expect(ax.enableManualAccessibilityCalls == [electronApp.pid, electronApp.pid])
        #expect(scheduler.pendingCount == 1)

        // A different bundle ID reusing the same PID is also treated as a new process.
        let reusedPIDApp = AXAppIdentity(pid: electronApp.pid, bundleID: "com.example.OtherElectron")
        workspace.activate(reusedPIDApp)
        #expect(ax.enableManualAccessibilityCalls == [electronApp.pid, electronApp.pid, electronApp.pid])
        #expect(scheduler.pendingCount == 1)
    }

    @Test("Focus found on a later retry attaches normally and stops retrying")
    func focusFoundOnLaterRetryAttachesNormally() {
        let scheduler = FakeFocusRetryScheduler()
        let (watcher, workspace, ax, observation) = makeFakeWatcher(
            focusRetryMaxAttempts: 5,
            focusRetryDelay: 0.1,
            focusRetryScheduler: { delay, action in scheduler.schedule(delay: delay, action: action) }
        )
        let electronApp = AXAppIdentity(pid: 4401, bundleID: "com.example.ElectronApp")
        let editor = FakeAXElement(id: "electron-composer", value: "Hello wrld.")
        ax.manualAccessibilityByPID[electronApp.pid] = false
        var changes: [FieldSnapshot] = []
        watcher.onFieldChanged = { changes.append($0) }

        workspace.frontmost = electronApp
        watcher.start()

        #expect(ax.enableManualAccessibilityCalls == [electronApp.pid])
        #expect(observation.observed.isEmpty)
        #expect(scheduler.pendingCount == 1)

        // First retry still sees no focused element and schedules one more retry.
        #expect(scheduler.runNext())
        #expect(observation.observed.isEmpty)
        #expect(scheduler.pendingCount == 1)

        // Second retry finds focus, attaches, stops retrying, and observes edits.
        ax.focusedByPID[electronApp.pid] = editor
        #expect(scheduler.runNext())
        #expect(observation.observed.count == 1)
        #expect(scheduler.pendingCount == 0)
        #expect(ax.enableManualAccessibilityCalls == [electronApp.pid])

        editor.value = "Hello wrld. More text."
        observation.triggerElement(editor, kAXValueChangedNotification as String)
        #expect(changes.count == 1)
        #expect(changes[0].text == "Hello wrld. More text.")
    }

    @Test("Pending retries are cancelled on app switch and watcher stop")
    func retriesCancelledOnAppSwitchAndStop() {
        let scheduler = FakeFocusRetryScheduler()
        let (watcher, workspace, ax, observation) = makeFakeWatcher(
            focusRetryMaxAttempts: 5,
            focusRetryDelay: 0.1,
            focusRetryScheduler: { delay, action in scheduler.schedule(delay: delay, action: action) }
        )
        let electronApp = AXAppIdentity(pid: 4501, bundleID: "com.example.ElectronApp")
        let otherApp = AXAppIdentity(pid: 4502, bundleID: "com.apple.TextEdit")
        let staleEditor = FakeAXElement(id: "stale-electron", value: "Stale.")
        ax.manualAccessibilityByPID[electronApp.pid] = false

        workspace.frontmost = electronApp
        watcher.start()
        #expect(scheduler.pendingCount == 1)

        workspace.activate(otherApp)
        #expect(scheduler.pendingCount == 0)
        #expect(scheduler.cancelledCount == 1)

        // Return to the same pid and bundle while the old cancelled retry is still queued.
        // The old callback must be ignored solely by the generation check.
        workspace.activate(electronApp)
        #expect(ax.enableManualAccessibilityCalls == [electronApp.pid])
        #expect(scheduler.pendingCount == 1)

        let readsBeforeStale = ax.focusedElementReadCalls.count
        ax.focusedByPID[electronApp.pid] = staleEditor
        #expect(scheduler.runNextEvenIfCancelled())
        #expect(ax.focusedElementReadCalls.count == readsBeforeStale)
        #expect(observation.attachedPID == electronApp.pid)
        #expect(observation.observed.isEmpty)
        #expect(staleEditor.valueReadCount == 0)
        #expect(scheduler.pendingCount == 1)

        // The newly armed retry still runs and attaches normally.
        #expect(scheduler.runNext())
        #expect(ax.retryFocusedElementReadCalls == [electronApp.pid])
        #expect(observation.observed.count == 1)
        #expect(scheduler.pendingCount == 0)

        // Stop cancels pending retries as well.
        let secondElectron = AXAppIdentity(pid: 4503, bundleID: "com.example.ElectronTwo")
        ax.manualAccessibilityByPID[secondElectron.pid] = false
        workspace.activate(secondElectron)
        #expect(scheduler.pendingCount == 1)

        watcher.stop()
        #expect(scheduler.pendingCount == 0)
        #expect(scheduler.cancelledCount == 2)
    }

    @Test("Retry checks trust, frontmost identity, and live exclusions before reading AX")
    func retryEnforcesTrustAndLiveExclusions() {
        let scheduler = FakeFocusRetryScheduler()
        var excluded: [String] = []
        let (watcher, workspace, ax, _) = makeFakeWatcher(
            policyProvider: { ExclusionPolicy(excludedBundleIDs: excluded) },
            focusRetryMaxAttempts: 4,
            focusRetryDelay: 0.1,
            focusRetryScheduler: { delay, action in scheduler.schedule(delay: delay, action: action) }
        )
        let electronApp = AXAppIdentity(pid: 4601, bundleID: "com.example.ElectronDynamic")
        ax.manualAccessibilityByPID[electronApp.pid] = false

        workspace.frontmost = electronApp
        watcher.start()
        #expect(ax.focusedElementReadCalls == [electronApp.pid])
        #expect(scheduler.pendingCount == 1)

        // App becomes excluded before retry executes.
        excluded.append("com.example.ElectronDynamic")
        #expect(scheduler.runNext())
        #expect(ax.focusedElementReadCalls == [electronApp.pid])
        #expect(scheduler.pendingCount == 0)

        // Trust revoked before retry executes blocks further reads.
        excluded.removeAll()
        let secondApp = AXAppIdentity(pid: 4602, bundleID: "com.example.ElectronTrust")
        ax.manualAccessibilityByPID[secondApp.pid] = false
        workspace.activate(secondApp)
        #expect(ax.focusedElementReadCalls == [electronApp.pid, secondApp.pid])
        #expect(scheduler.pendingCount == 1)

        workspace.trusted = false
        #expect(scheduler.runNext())
        #expect(ax.focusedElementReadCalls == [electronApp.pid, secondApp.pid])
        #expect(scheduler.pendingCount == 0)
    }

    @Test("Failed enable does not retry and does not spam enable calls on the same process")
    func failedEnableMarksProcessWithoutRetrying() {
        let scheduler = FakeFocusRetryScheduler()
        let (watcher, workspace, ax, observation) = makeFakeWatcher(
            focusRetryMaxAttempts: 3,
            focusRetryDelay: 0.1,
            focusRetryScheduler: { delay, action in scheduler.schedule(delay: delay, action: action) }
        )
        let electronApp = AXAppIdentity(pid: 4701, bundleID: "com.example.ElectronReadOnly")
        let otherApp = AXAppIdentity(pid: 4702, bundleID: "com.apple.TextEdit")
        ax.manualAccessibilityByPID[electronApp.pid] = false
        ax.enableManualAccessibilitySucceeds = false

        workspace.frontmost = electronApp
        watcher.start()
        observation.triggerFocusChanged()

        #expect(ax.enableManualAccessibilityCalls == [electronApp.pid])
        #expect(scheduler.pendingCount == 0)

        // A later activation may try enabling again until it succeeds once.
        workspace.activate(otherApp)
        ax.enableManualAccessibilitySucceeds = true
        workspace.activate(electronApp)
        #expect(ax.enableManualAccessibilityCalls == [electronApp.pid, electronApp.pid])
        #expect(scheduler.pendingCount == 1)

        // Once enable succeeds, later activations never set it again for this process.
        _ = scheduler.runAll()
        workspace.activate(otherApp)
        workspace.activate(electronApp)
        #expect(ax.enableManualAccessibilityCalls == [electronApp.pid, electronApp.pid])
        #expect(scheduler.pendingCount == 0)
    }

    @Test("Manual AX messaging timeout is capped at 0.05 s and default stays 0.3 s")
    func manualAXMessagingTimeoutCapped() {
        #expect(SystemAXBridge.manualAXMessagingTimeout > 0)
        #expect(SystemAXBridge.manualAXMessagingTimeout <= 0.05)
        #expect(SystemAXBridge.defaultMessagingTimeout == 0.3)
    }

    @Test("Retry sequence stops immediately when app returns cannotComplete")
    func retryStopsOnCannotComplete() {
        let scheduler = FakeFocusRetryScheduler()
        let (watcher, workspace, ax, _) = makeFakeWatcher(
            focusRetryMaxAttempts: 10,
            focusRetryDelay: 0.1,
            focusRetryScheduler: { delay, action in scheduler.schedule(delay: delay, action: action) }
        )
        let electronApp = AXAppIdentity(pid: 4801, bundleID: "com.example.ElectronStalled")
        let otherApp = AXAppIdentity(pid: 4802, bundleID: "com.apple.TextEdit")
        ax.manualAccessibilityByPID[electronApp.pid] = false
        ax.retryFocusedElementResults = [.cannotComplete]

        workspace.frontmost = electronApp
        watcher.start()
        #expect(scheduler.pendingCount == 1)

        #expect(scheduler.runNext())
        #expect(ax.retryFocusedElementReadCalls == [electronApp.pid])
        #expect(scheduler.pendingCount == 0)

        // Retries stopped due to timeout, so returning does not re-arm a stale pending sequence.
        workspace.activate(otherApp)
        workspace.activate(electronApp)
        #expect(ax.enableManualAccessibilityCalls == [electronApp.pid])
        #expect(scheduler.pendingCount == 0)
    }

    @Test("Timed-out enable still retries once per activation and allows re-enable on later activation")
    func timedOutEnableRetriesAndReattemptsOnLaterActivation() {
        let scheduler = FakeFocusRetryScheduler()
        let (watcher, workspace, ax, observation) = makeFakeWatcher(
            focusRetryMaxAttempts: 3,
            focusRetryDelay: 0.1,
            focusRetryScheduler: { delay, action in scheduler.schedule(delay: delay, action: action) }
        )
        let electronApp = AXAppIdentity(pid: 4901, bundleID: "com.example.ElectronSlowEnable")
        let otherApp = AXAppIdentity(pid: 4902, bundleID: "com.apple.TextEdit")
        ax.manualAccessibilityByPID[electronApp.pid] = false
        ax.enableManualAccessibilityResult = .cannotComplete

        workspace.frontmost = electronApp
        watcher.start()

        #expect(ax.enableManualAccessibilityCalls == [electronApp.pid])
        #expect(scheduler.pendingCount == 1)

        // Focus notifications during the same activation never re-enable or restart retries.
        observation.triggerFocusChanged()
        #expect(ax.enableManualAccessibilityCalls == [electronApp.pid])
        #expect(scheduler.pendingCount == 1)

        // A stalled app stops after one retry read.
        ax.retryFocusedElementResults = [.cannotComplete]
        #expect(scheduler.runNext())
        #expect(ax.retryFocusedElementReadCalls == [electronApp.pid])
        #expect(scheduler.pendingCount == 0)

        // Later activation can retry enabling because the prior enable never succeeded.
        workspace.activate(otherApp)
        ax.enableManualAccessibilityResult = .succeeded
        workspace.activate(electronApp)
        #expect(ax.enableManualAccessibilityCalls == [electronApp.pid, electronApp.pid])
        #expect(scheduler.pendingCount == 1)

        // Once succeeded, later activations never call enable again.
        _ = scheduler.runAll()
        workspace.activate(otherApp)
        workspace.activate(electronApp)
        #expect(ax.enableManualAccessibilityCalls == [electronApp.pid, electronApp.pid])
        #expect(scheduler.pendingCount == 0)
    }

    @Test("Returning while retries are pending re-arms one bounded sequence without re-enabling")
    func returningWithPendingRetriesRearmsWithoutReenabling() {
        let scheduler = FakeFocusRetryScheduler()
        let (watcher, workspace, ax, observation) = makeFakeWatcher(
            focusRetryMaxAttempts: 3,
            focusRetryDelay: 0.1,
            focusRetryScheduler: { delay, action in scheduler.schedule(delay: delay, action: action) }
        )
        let electronApp = AXAppIdentity(pid: 5001, bundleID: "com.example.ElectronSwitch")
        let otherApp = AXAppIdentity(pid: 5002, bundleID: "com.apple.TextEdit")
        ax.manualAccessibilityByPID[electronApp.pid] = false

        workspace.frontmost = electronApp
        watcher.start()
        #expect(ax.enableManualAccessibilityCalls == [electronApp.pid])
        #expect(scheduler.pendingCount == 1)

        // Switch away before retries finish, then return while focus is still nil.
        workspace.activate(otherApp)
        #expect(scheduler.pendingCount == 0)

        workspace.activate(electronApp)
        #expect(ax.enableManualAccessibilityCalls == [electronApp.pid])
        #expect(scheduler.pendingCount == 1)

        // Extra focus notifications do not start additional sequences.
        observation.triggerFocusChanged()
        #expect(scheduler.pendingCount == 1)

        // Exhausting the new sequence runs focusRetryMaxAttempts reads and clears re-arm state.
        let ran = scheduler.runAll()
        #expect(ran == 3)
        #expect(ax.retryFocusedElementReadCalls == [electronApp.pid, electronApp.pid, electronApp.pid])
        #expect(scheduler.pendingCount == 0)

        workspace.activate(otherApp)
        workspace.activate(electronApp)
        #expect(ax.enableManualAccessibilityCalls == [electronApp.pid])
        #expect(scheduler.pendingCount == 0)
    }

    @Test("Returning after timed-out enable that landed marks succeeded and re-arms without re-enabling")
    func returningAfterTimedOutEnableThatLandedRearmsWithoutSetting() {
        let scheduler = FakeFocusRetryScheduler()
        let (watcher, workspace, ax, _) = makeFakeWatcher(
            focusRetryMaxAttempts: 3,
            focusRetryDelay: 0.1,
            focusRetryScheduler: { delay, action in scheduler.schedule(delay: delay, action: action) }
        )
        let electronApp = AXAppIdentity(pid: 5011, bundleID: "com.example.ElectronLanded")
        let otherApp = AXAppIdentity(pid: 5012, bundleID: "com.apple.TextEdit")
        ax.manualAccessibilityByPID[electronApp.pid] = false
        ax.enableManualAccessibilityResult = .cannotComplete

        workspace.frontmost = electronApp
        watcher.start()
        #expect(ax.enableManualAccessibilityCalls == [electronApp.pid])
        #expect(scheduler.pendingCount == 1)

        // Simulate the timed-out set landing while user switches away and back.
        workspace.activate(otherApp)
        ax.manualAccessibilityByPID[electronApp.pid] = true
        workspace.activate(electronApp)

        #expect(ax.enableManualAccessibilityCalls == [electronApp.pid])
        #expect(scheduler.pendingCount == 1)
    }
}
