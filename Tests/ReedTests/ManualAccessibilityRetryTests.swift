import AppKit
import ApplicationServices
import Foundation
import ReedCore
import Testing

@testable import ReedKit

@Suite("Manual Accessibility async focus retry")
struct ManualAccessibilityRetryTests {
    @Test("Excluded or untrusted app never probes or enables AXManualAccessibility")
    func excludedOrUntrustedAppNeverProbesOrEnables() {
        let scheduler = FakeFocusRetryScheduler()
        let (watcher, workspace, ax, observation) = makeFakeWatcher(
            focusRetryScheduler: { delay, action in scheduler.schedule(delay: delay, action: action) }
        )
        let excludedApp = AXAppIdentity(pid: 4100, bundleID: "com.microsoft.VSCode")
        workspace.frontmost = excludedApp
        ax.manualAccessibilityByPID[excludedApp.pid] = false

        watcher.start()

        #expect(observation.attachedPID == nil)
        #expect(ax.focusedElementReadCalls.isEmpty)
        #expect(ax.manualAXCallLog.isEmpty)
        #expect(scheduler.pendingCount == 0)

        workspace.trusted = false
        let allowedApp = AXAppIdentity(pid: 4101, bundleID: "com.example.ElectronUntrusted")
        ax.manualAccessibilityByPID[allowedApp.pid] = false
        workspace.activate(allowedApp)

        #expect(observation.attachedPID == nil)
        #expect(ax.focusedElementReadCalls.isEmpty)
        #expect(ax.manualAXCallLog.isEmpty)
        #expect(scheduler.pendingCount == 0)
    }

    @Test("Unsupported attribute stops immediately and enabled attribute skips enable")
    func unsupportedStopsAndEnabledSkipsEnable() {
        let scheduler = FakeFocusRetryScheduler()
        let (watcher, workspace, ax, _) = makeFakeWatcher(
            focusRetryScheduler: { delay, action in scheduler.schedule(delay: delay, action: action) }
        )
        let nativeApp = AXAppIdentity(pid: 4201, bundleID: "com.apple.TextEdit")
        let enabledApp = AXAppIdentity(pid: 4202, bundleID: "com.example.ElectronEnabled")
        let editor = FakeAXElement(id: "enabled-editor", value: "Ready.")
        ax.manualAccessibilityByPID[enabledApp.pid] = true

        workspace.frontmost = nativeApp
        watcher.start()

        // No manual AX call runs synchronously on activation.
        #expect(ax.manualAXCallLog.isEmpty)
        #expect(scheduler.pendingCount == 1)
        #expect(scheduler.scheduledDelays == [0.1])

        #expect(scheduler.runNext())
        #expect(ax.manualAXCallLog == ["probe"])
        #expect(ax.enableManualAccessibilityCalls.isEmpty)
        #expect(ax.retryFocusedElementReadCalls.isEmpty)
        #expect(scheduler.pendingCount == 0)

        workspace.activate(enabledApp)
        #expect(scheduler.runNext())
        #expect(ax.manualAXCallLog == ["probe", "probe"])
        #expect(scheduler.pendingCount == 1)

        ax.focusedByPID[enabledApp.pid] = editor
        #expect(scheduler.runNext())
        #expect(ax.manualAXCallLog == ["probe", "probe", "readFocus"])
        #expect(ax.enableManualAccessibilityCalls.isEmpty)
        #expect(scheduler.pendingCount == 0)
    }

    @Test("Timeouts in every phase recover within the budget and attach")
    func timeoutsInEachPhaseStillAttach() {
        let scheduler = FakeFocusRetryScheduler()
        let (watcher, workspace, ax, observation) = makeFakeWatcher(
            focusRetryMaxAttempts: 15,
            focusRetryDelay: 0.1,
            focusRetryScheduler: { delay, action in scheduler.schedule(delay: delay, action: action) }
        )
        let electronApp = AXAppIdentity(pid: 4301, bundleID: "com.example.ElectronSlow")
        let editor = FakeAXElement(id: "electron-composer", value: "Hello wrld.")
        var changes: [FieldSnapshot] = []
        watcher.onFieldChanged = { changes.append($0) }

        ax.manualAccessibilityResults = [.cannotComplete, .disabled, .disabled]
        ax.enableManualAccessibilityResults = [.cannotComplete, .succeeded]
        ax.retryFocusedElementResults = [.cannotComplete, .empty, .cannotComplete, .focused(editor)]

        workspace.frontmost = electronApp
        watcher.start()

        // Each tick runs exactly one manual AX call.
        let expectedCalls = [
            "probe",  // cannotComplete -> probe
            "probe",  // disabled -> enable
            "enable",  // cannotComplete -> readFocus(returnToProbeIfEmpty: true)
            "readFocus",  // cannotComplete -> stay in readFocus(true)
            "readFocus",  // empty -> return to probe
            "probe",  // disabled -> enable
            "enable",  // succeeded -> remember + readFocus(false)
            "readFocus",  // cannotComplete -> stay in readFocus(false)
            "readFocus",  // focused -> attach and stop
        ]
        for (index, expected) in expectedCalls.enumerated() {
            #expect(scheduler.pendingCount == 1)
            #expect(scheduler.runNext())
            #expect(ax.manualAXCallLog.count == index + 1)
            #expect(ax.manualAXCallLog.last == expected)
        }

        #expect(scheduler.pendingCount == 0)
        #expect(observation.observed.count == 1)
        #expect(ax.enableManualAccessibilityCalls == [electronApp.pid, electronApp.pid])
        #expect(scheduler.scheduledDelays == Array(repeating: 0.1, count: expectedCalls.count))

        editor.value = "Hello wrld. More text."
        observation.triggerElement(editor, kAXValueChangedNotification as String)
        #expect(changes.count == 1)
        #expect(changes[0].text == "Hello wrld. More text.")
    }

    @Test("Timed-out enable that actually landed attaches on the next readFocus without re-enabling")
    func timedOutEnableThatLandedAttachesImmediately() {
        let scheduler = FakeFocusRetryScheduler()
        let (watcher, workspace, ax, observation) = makeFakeWatcher(
            focusRetryScheduler: { delay, action in scheduler.schedule(delay: delay, action: action) }
        )
        let electronApp = AXAppIdentity(pid: 4302, bundleID: "com.example.ElectronLanded")
        let editor = FakeAXElement(id: "landed-composer", value: "Typed.")
        ax.manualAccessibilityByPID[electronApp.pid] = false
        ax.enableManualAccessibilityResults = [.cannotComplete]
        ax.retryFocusedElementResults = [.focused(editor)]

        workspace.frontmost = electronApp
        watcher.start()

        #expect(scheduler.runAll() == 3)
        #expect(ax.manualAXCallLog == ["probe", "enable", "readFocus"])
        #expect(observation.observed.count == 1)
        #expect(scheduler.pendingCount == 0)
    }

    @Test("Timed-out enable followed by empty focus and enabled probe skips re-enable")
    func timedOutEnableEmptyFocusThenEnabledProbeSkipsReenable() {
        let scheduler = FakeFocusRetryScheduler()
        let (watcher, workspace, ax, observation) = makeFakeWatcher(
            focusRetryScheduler: { delay, action in scheduler.schedule(delay: delay, action: action) }
        )
        let electronApp = AXAppIdentity(pid: 4303, bundleID: "com.example.ElectronDelayedFocus")
        let editor = FakeAXElement(id: "delayed-composer", value: "Hi.")
        ax.manualAccessibilityResults = [.disabled, .enabled]
        ax.enableManualAccessibilityResults = [.cannotComplete]
        ax.retryFocusedElementResults = [.empty, .focused(editor)]

        workspace.frontmost = electronApp
        watcher.start()

        #expect(scheduler.runAll() == 5)
        #expect(ax.manualAXCallLog == ["probe", "enable", "readFocus", "probe", "readFocus"])
        #expect(ax.enableManualAccessibilityCalls == [electronApp.pid])
        #expect(observation.observed.count == 1)
        #expect(scheduler.pendingCount == 0)
    }

    @Test("Hung app stops at the default 15-tick budget with no early timeout stop")
    func hungAppStopsAtDefaultBudget() {
        let scheduler = FakeFocusRetryScheduler()
        let (watcher, workspace, ax, _) = makeFakeWatcher(
            focusRetryScheduler: { delay, action in scheduler.schedule(delay: delay, action: action) }
        )
        let hungApp = AXAppIdentity(pid: 4401, bundleID: "com.example.ElectronHung")
        ax.manualAccessibilityResults = Array(repeating: .cannotComplete, count: 20)

        workspace.frontmost = hungApp
        watcher.start()

        let ticks = scheduler.runAll()
        #expect(ticks == 15)
        #expect(ax.manualAXCallLog == Array(repeating: "probe", count: 15))
        #expect(scheduler.pendingCount == 0)

        // A hung readFocus after enable also exhausts the same total 15-tick budget.
        let hungFocusApp = AXAppIdentity(pid: 4402, bundleID: "com.example.ElectronHungFocus")
        ax.manualAXCallLog.removeAll()
        ax.manualAccessibilityResults = [.disabled]
        ax.enableManualAccessibilityResults = [.succeeded]
        ax.retryFocusedElementResults = Array(repeating: .cannotComplete, count: 20)

        workspace.activate(hungFocusApp)
        let focusTicks = scheduler.runAll()
        #expect(focusTicks == 15)
        #expect(ax.manualAXCallLog.count == 15)
        #expect(ax.manualAXCallLog.prefix(2) == ["probe", "enable"])
        #expect(ax.manualAXCallLog.dropFirst(2).allSatisfy { $0 == "readFocus" })
        #expect(scheduler.pendingCount == 0)
    }

    @Test("Enable is never repeated after success even while attribute still reads false")
    func enableNeverRepeatedAfterSuccessUntilTerminatedOrStopped() {
        let scheduler = FakeFocusRetryScheduler()
        let (watcher, workspace, ax, _) = makeFakeWatcher(
            focusRetryMaxAttempts: 4,
            focusRetryDelay: 0.1,
            focusRetryScheduler: { delay, action in scheduler.schedule(delay: delay, action: action) }
        )
        let electronApp = AXAppIdentity(pid: 4501, bundleID: "com.example.Electron45")
        let otherApp = AXAppIdentity(pid: 4502, bundleID: "com.apple.TextEdit")
        ax.manualAccessibilityByPID[electronApp.pid] = false
        ax.enableManualAccessibilityUpdatesState = false

        workspace.frontmost = electronApp
        watcher.start()
        #expect(scheduler.runAll() == 4)
        #expect(ax.manualAXCallLog == ["probe", "enable", "readFocus", "readFocus"])
        #expect(ax.enableManualAccessibilityCalls == [electronApp.pid])

        // Switching away and back starts directly at readFocus and never probes or sets again.
        ax.manualAXCallLog.removeAll()
        workspace.activate(otherApp)
        workspace.activate(electronApp)
        #expect(scheduler.runAll() == 4)
        #expect(ax.manualAXCallLog == ["readFocus", "readFocus", "readFocus", "readFocus"])
        #expect(ax.enableManualAccessibilityCalls == [electronApp.pid])

        // Termination clears the remembered process so a relaunched process reusing the PID enables again.
        ax.manualAXCallLog.removeAll()
        workspace.terminate(electronApp.pid)
        workspace.activate(electronApp)
        #expect(scheduler.runAll() == 4)
        #expect(ax.manualAXCallLog == ["probe", "enable", "readFocus", "readFocus"])
        #expect(ax.enableManualAccessibilityCalls == [electronApp.pid, electronApp.pid])

        // A different bundle ID reusing the same PID is treated as a new process.
        ax.manualAXCallLog.removeAll()
        let reusedPIDApp = AXAppIdentity(pid: electronApp.pid, bundleID: "com.example.OtherElectron")
        workspace.activate(reusedPIDApp)
        #expect(scheduler.runAll() == 4)
        #expect(ax.manualAXCallLog == ["probe", "enable", "readFocus", "readFocus"])
        #expect(ax.enableManualAccessibilityCalls == [electronApp.pid, electronApp.pid, electronApp.pid])

        // stop() clears the remembered process as well.
        watcher.stop()
        ax.manualAXCallLog.removeAll()
        workspace.frontmost = reusedPIDApp
        watcher.start()
        #expect(scheduler.runAll() == 4)
        #expect(ax.manualAXCallLog == ["probe", "enable", "readFocus", "readFocus"])
    }

    @Test("Definite enable failure stops immediately without retrying")
    func definiteEnableFailureStopsImmediately() {
        let scheduler = FakeFocusRetryScheduler()
        let (watcher, workspace, ax, observation) = makeFakeWatcher(
            focusRetryScheduler: { delay, action in scheduler.schedule(delay: delay, action: action) }
        )
        let electronApp = AXAppIdentity(pid: 4601, bundleID: "com.example.ElectronReadOnly")
        let otherApp = AXAppIdentity(pid: 4602, bundleID: "com.apple.TextEdit")
        ax.manualAccessibilityByPID[electronApp.pid] = false
        ax.enableManualAccessibilityResult = .failed

        workspace.frontmost = electronApp
        watcher.start()
        #expect(scheduler.runAll() == 2)
        #expect(ax.manualAXCallLog == ["probe", "enable"])
        #expect(scheduler.pendingCount == 0)

        // Focus notifications do not restart a stopped loop.
        observation.triggerFocusChanged()
        #expect(scheduler.pendingCount == 0)

        // Returning on a later activation may try again because enable never succeeded.
        ax.manualAXCallLog.removeAll()
        ax.enableManualAccessibilityResult = .succeeded
        workspace.activate(otherApp)
        workspace.activate(electronApp)
        #expect(scheduler.runNext())
        #expect(scheduler.runNext())
        #expect(ax.manualAXCallLog == ["probe", "enable"])
        #expect(scheduler.pendingCount == 1)
    }

    @Test("Switch away and back attaches cleanly and A -> B -> A stale callback does nothing")
    func switchAwayAndBackAndStaleCallbackIgnored() {
        let scheduler = FakeFocusRetryScheduler()
        let (watcher, workspace, ax, observation) = makeFakeWatcher(
            focusRetryMaxAttempts: 5,
            focusRetryDelay: 0.1,
            focusRetryScheduler: { delay, action in scheduler.schedule(delay: delay, action: action) }
        )
        let electronApp = AXAppIdentity(pid: 4701, bundleID: "com.example.ElectronSwitch")
        let otherApp = AXAppIdentity(pid: 4702, bundleID: "com.apple.TextEdit")
        let otherEditor = FakeAXElement(id: "other-editor", value: "Other.")
        let staleEditor = FakeAXElement(id: "stale-editor", value: "Stale.")
        let realEditor = FakeAXElement(id: "real-editor", value: "Fresh.")
        ax.manualAccessibilityByPID[electronApp.pid] = false
        ax.focusedByPID[otherApp.pid] = otherEditor

        workspace.frontmost = electronApp
        watcher.start()
        #expect(scheduler.pendingCount == 1)

        // Switch away cancels loop A.
        workspace.activate(otherApp)
        #expect(scheduler.pendingCount == 0)
        #expect(scheduler.cancelledCount == 1)

        // Switch back to A schedules a new loop while old cancelled callback is still queued.
        workspace.activate(electronApp)
        #expect(scheduler.pendingCount == 1)

        let readsBeforeStale = ax.manualAXCallLog.count
        ax.focusedByPID[electronApp.pid] = staleEditor
        #expect(scheduler.runNextEvenIfCancelled())
        #expect(ax.manualAXCallLog.count == readsBeforeStale)
        #expect(observation.attachedPID == electronApp.pid)
        #expect(observation.observed.isEmpty)
        #expect(staleEditor.valueReadCount == 0)
        #expect(scheduler.pendingCount == 1)

        // The new loop still runs probe -> enable -> readFocus and attaches.
        ax.focusedByPID[electronApp.pid] = realEditor
        #expect(scheduler.runAll() == 3)
        #expect(ax.manualAXCallLog == ["probe", "enable", "readFocus"])
        #expect(observation.observed.count == 1)
        #expect(observation.observed.first?.id == realEditor.id)
        #expect(scheduler.pendingCount == 0)
    }

    @Test("Every tick rechecks trust, frontmost identity, and live exclusions before making AX calls")
    func tickRechecksTrustIdentityAndExclusions() {
        let scheduler = FakeFocusRetryScheduler()
        var excluded: [String] = []
        let (watcher, workspace, ax, _) = makeFakeWatcher(
            policyProvider: { ExclusionPolicy(excludedBundleIDs: excluded) },
            focusRetryScheduler: { delay, action in scheduler.schedule(delay: delay, action: action) }
        )
        let dynamicApp = AXAppIdentity(pid: 4801, bundleID: "com.example.ElectronDynamic")
        ax.manualAccessibilityByPID[dynamicApp.pid] = false

        workspace.frontmost = dynamicApp
        watcher.start()
        excluded.append("com.example.ElectronDynamic")
        #expect(scheduler.runNext())
        #expect(ax.manualAXCallLog.isEmpty)
        #expect(scheduler.pendingCount == 0)

        excluded.removeAll()
        let trustApp = AXAppIdentity(pid: 4802, bundleID: "com.example.ElectronTrust")
        ax.manualAccessibilityByPID[trustApp.pid] = false
        workspace.activate(trustApp)
        workspace.trusted = false
        #expect(scheduler.runNext())
        #expect(ax.manualAXCallLog.isEmpty)
        #expect(scheduler.pendingCount == 0)

        workspace.trusted = true
        let switchedApp = AXAppIdentity(pid: 4803, bundleID: "com.example.ElectronFrontmost")
        let silentOtherApp = AXAppIdentity(pid: 4804, bundleID: "com.apple.Notes")
        ax.manualAccessibilityByPID[switchedApp.pid] = false
        workspace.activate(switchedApp)
        workspace.frontmost = silentOtherApp
        #expect(scheduler.runNext())
        #expect(ax.manualAXCallLog.isEmpty)
        #expect(scheduler.pendingCount == 0)
    }

    @Test("Focus notifications never start loops and finding focus cancels a running loop")
    func focusNotificationsDoNotStartLoopsAndCancelOnFocus() {
        let scheduler = FakeFocusRetryScheduler()
        let (watcher, workspace, ax, observation) = makeFakeWatcher(
            focusRetryMaxAttempts: 4,
            focusRetryDelay: 0.1,
            focusRetryScheduler: { delay, action in scheduler.schedule(delay: delay, action: action) }
        )
        let electronApp = AXAppIdentity(pid: 4901, bundleID: "com.example.ElectronFocusNotif")
        let editor = FakeAXElement(id: "notif-editor", value: "Hello.")
        ax.manualAccessibilityByPID[electronApp.pid] = false

        workspace.frontmost = electronApp
        watcher.start()
        #expect(scheduler.pendingCount == 1)

        // Focus notification with nil focus leaves the existing loop untouched.
        observation.triggerFocusChanged()
        #expect(scheduler.pendingCount == 1)
        #expect(ax.manualAXCallLog.isEmpty)

        // Exhaust the loop; focus notifications must not start another loop.
        #expect(scheduler.runAll() == 4)
        #expect(scheduler.pendingCount == 0)
        ax.manualAXCallLog.removeAll()
        observation.triggerFocusChanged()
        #expect(scheduler.pendingCount == 0)
        #expect(ax.manualAXCallLog.isEmpty)

        // Start a new loop via activation, then find focus via notification: loop is cancelled.
        let secondApp = AXAppIdentity(pid: 4902, bundleID: "com.example.ElectronCancelByNotif")
        ax.manualAccessibilityByPID[secondApp.pid] = false
        workspace.activate(secondApp)
        #expect(scheduler.pendingCount == 1)

        ax.focusedByPID[secondApp.pid] = editor
        observation.triggerFocusChanged()
        #expect(observation.observed.count == 1)
        #expect(scheduler.pendingCount == 0)
        #expect(scheduler.cancelledCount >= 1)
    }

    @Test("Hotkey with no focus starts one loop without checking, attaches, and second press returns snapshot")
    func hotkeyStartsLoopAttachesAndSecondPressReturnsSnapshot() {
        let scheduler = FakeFocusRetryScheduler()
        let (watcher, workspace, ax, observation) = makeFakeWatcher(
            focusRetryMaxAttempts: 4,
            focusRetryDelay: 0.1,
            focusRetryScheduler: { delay, action in scheduler.schedule(delay: delay, action: action) }
        )
        let electronApp = AXAppIdentity(pid: 5001, bundleID: "com.example.ElectronHotkey")
        let editor = FakeAXElement(id: "hotkey-editor", value: "Fix ths sentence.")
        ax.manualAccessibilityByPID[electronApp.pid] = false
        var fieldChanges: [FieldSnapshot] = []
        watcher.onFieldChanged = { fieldChanges.append($0) }

        // Exhaust the initial activation loop while unfocused.
        workspace.frontmost = electronApp
        watcher.start()
        #expect(scheduler.runAll() == 4)
        ax.manualAXCallLog.removeAll()
        ax.focusedElementReadCalls.removeAll()

        // Pressing hotkey with no focus returns nil and starts one loop without synchronous manual AX calls.
        #expect(watcher.captureCurrentFocusedSnapshot() == nil)
        #expect(ax.focusedElementReadCalls == [electronApp.pid])
        #expect(ax.manualAXCallLog.isEmpty)
        #expect(scheduler.pendingCount == 1)

        // Pressing hotkey again while loop is running keeps a single loop.
        #expect(watcher.captureCurrentFocusedSnapshot() == nil)
        #expect(scheduler.pendingCount == 1)

        // Previously enabled process starts at readFocus; empty tick reads no value and triggers no check.
        #expect(scheduler.runNext())
        #expect(ax.manualAXCallLog == ["readFocus"])
        #expect(observation.observed.isEmpty)
        #expect(editor.valueReadCount == 0)
        #expect(fieldChanges.isEmpty)

        // Focus appears on the next tick: field attaches with no automatic check.
        ax.focusedByPID[electronApp.pid] = editor
        #expect(scheduler.runNext())
        #expect(ax.manualAXCallLog == ["readFocus", "readFocus"])
        #expect(observation.observed.count == 1)
        #expect(scheduler.pendingCount == 0)
        #expect(fieldChanges.isEmpty)

        // Second hotkey press returns the snapshot for the attached field.
        let snapshot = watcher.captureCurrentFocusedSnapshot()
        #expect(snapshot?.text == "Fix ths sentence.")
        let expectedRange = NSRange(location: 0, length: ("Fix ths sentence." as NSString).length)
        #expect(snapshot?.sentenceRange == expectedRange)
        #expect(fieldChanges.isEmpty)
    }

    @Test("Hotkey near end of a running loop restores full budget and later focus attaches")
    func hotkeyNearEndOfRunningLoopRestoresFullBudget() {
        let scheduler = FakeFocusRetryScheduler()
        let (watcher, workspace, ax, observation) = makeFakeWatcher(
            focusRetryMaxAttempts: 4,
            focusRetryDelay: 0.1,
            focusRetryScheduler: { delay, action in scheduler.schedule(delay: delay, action: action) }
        )
        let electronApp = AXAppIdentity(pid: 5002, bundleID: "com.example.ElectronBudgetReset")
        let editor = FakeAXElement(id: "late-editor", value: "Arrived late.")
        ax.manualAccessibilityByPID[electronApp.pid] = false
        var fieldChanges: [FieldSnapshot] = []
        watcher.onFieldChanged = { fieldChanges.append($0) }

        workspace.frontmost = electronApp
        watcher.start()

        // Spend 3 of 4 ticks so only 1 remains.
        #expect(scheduler.runNext())
        #expect(scheduler.runNext())
        #expect(scheduler.runNext())
        #expect(scheduler.pendingCount == 1)

        // Hotkey press restores the full 4-tick budget without adding a second loop.
        #expect(watcher.captureCurrentFocusedSnapshot() == nil)
        #expect(scheduler.pendingCount == 1)

        // 3 more unfocused ticks keep the loop alive (would have stopped after 1 without reset).
        #expect(scheduler.runNext())
        #expect(scheduler.runNext())
        #expect(scheduler.runNext())
        #expect(scheduler.pendingCount == 1)

        // Focus arriving on the 4th tick after reset still attaches with no automatic check.
        ax.focusedByPID[electronApp.pid] = editor
        #expect(scheduler.runNext())
        #expect(observation.observed.count == 1)
        #expect(scheduler.pendingCount == 0)
        #expect(fieldChanges.isEmpty)

        // Reset grants exactly one full budget, not an unbounded loop.
        let hungApp = AXAppIdentity(pid: 5003, bundleID: "com.example.ElectronResetBound")
        ax.manualAccessibilityByPID[hungApp.pid] = false
        workspace.activate(hungApp)
        #expect(scheduler.runNext())
        #expect(scheduler.runNext())
        #expect(scheduler.runNext())
        #expect(watcher.captureCurrentFocusedSnapshot() == nil)
        #expect(scheduler.runAll() == 4)
        #expect(scheduler.pendingCount == 0)
    }

    @Test("Loop reads no text value beyond what normal attachment reads")
    func loopReadsNoTextValueBeyondNormalAttachment() {
        let scheduler = FakeFocusRetryScheduler()
        let (watcher, workspace, ax, observation) = makeFakeWatcher(
            focusRetryMaxAttempts: 5,
            focusRetryDelay: 0.1,
            focusRetryScheduler: { delay, action in scheduler.schedule(delay: delay, action: action) }
        )

        // Baseline: normal synchronous attachment on a focused native field.
        let nativeApp = AXAppIdentity(pid: 5011, bundleID: "com.apple.TextEdit")
        let nativeEditor = FakeAXElement(id: "native-editor", value: "Baseline text.")
        ax.focusedByPID[nativeApp.pid] = nativeEditor
        workspace.frontmost = nativeApp
        watcher.start()
        let normalValueReads = nativeEditor.valueReadCount
        #expect(normalValueReads == 1)

        // Electron loop reads zero values during probe, enable, and failed/empty focus reads.
        let electronApp = AXAppIdentity(pid: 5012, bundleID: "com.example.ElectronPrivacy")
        let loopEditor = FakeAXElement(id: "loop-editor", value: "Private draft.")
        ax.manualAccessibilityByPID[electronApp.pid] = false
        ax.retryFocusedElementResults = [.cannotComplete, .empty, .focused(loopEditor)]
        workspace.activate(electronApp)

        #expect(scheduler.runNext())  // probe
        #expect(scheduler.runNext())  // enable
        #expect(scheduler.runNext())  // readFocus -> cannotComplete
        #expect(scheduler.runNext())  // readFocus -> empty
        #expect(loopEditor.valueReadCount == 0)

        #expect(scheduler.runNext())  // readFocus -> focused -> attach
        #expect(observation.observed.count == 1)
        #expect(loopEditor.valueReadCount == normalValueReads)
        #expect(scheduler.pendingCount == 0)
    }

    @Test("Hotkey on unattached app reads focus once and respects switch, exclusion, trust, and secure guards")
    func hotkeyUnattachedReadsOnceAndRespectsGuards() {
        let scheduler = FakeFocusRetryScheduler()
        let (watcher, workspace, ax, observation) = makeFakeWatcher(
            focusRetryMaxAttempts: 4,
            focusRetryDelay: 0.1,
            focusRetryScheduler: { delay, action in scheduler.schedule(delay: delay, action: action) }
        )

        // Start while no app is frontmost, then hotkey runs on a newly frontmost Electron app.
        workspace.frontmost = nil
        watcher.start()
        let electronApp = AXAppIdentity(pid: 5101, bundleID: "com.example.ElectronNew")
        let otherApp = AXAppIdentity(pid: 5102, bundleID: "com.apple.TextEdit")
        let otherEditor = FakeAXElement(id: "other-editor", value: "Other.")
        ax.manualAccessibilityByPID[electronApp.pid] = false
        ax.focusedByPID[otherApp.pid] = otherEditor
        workspace.frontmost = electronApp

        #expect(watcher.captureCurrentFocusedSnapshot() == nil)
        #expect(ax.focusedElementReadCalls == [electronApp.pid])
        #expect(ax.manualAXCallLog.isEmpty)
        #expect(scheduler.pendingCount == 1)

        // Switching away cancels the loop.
        workspace.activate(otherApp)
        #expect(scheduler.pendingCount == 0)

        // Excluded and untrusted hotkeys never start a loop or probe.
        let excludedApp = AXAppIdentity(pid: 5104, bundleID: "com.microsoft.VSCode")
        ax.manualAccessibilityByPID[excludedApp.pid] = false
        workspace.frontmost = excludedApp
        #expect(watcher.captureCurrentFocusedSnapshot() == nil)
        #expect(scheduler.pendingCount == 0)
        #expect(ax.manualAXCallLog.isEmpty)

        workspace.trusted = false
        workspace.frontmost = electronApp
        #expect(watcher.captureCurrentFocusedSnapshot() == nil)
        #expect(scheduler.pendingCount == 0)
        #expect(ax.manualAXCallLog.isEmpty)
        workspace.trusted = true

        // A secure field cancels the loop, is never observed, and its value is never read.
        let secureApp = AXAppIdentity(pid: 5103, bundleID: "com.example.ElectronSecure")
        let passwordField = FakeAXElement(
            id: "password",
            metadata: AXFieldMetadata(
                role: "AXTextField",
                subrole: "AXSecureTextField",
                placeholder: nil,
                title: nil,
                help: nil,
                description: nil
            ),
            value: "secret"
        )
        ax.manualAccessibilityByPID[secureApp.pid] = false
        workspace.frontmost = secureApp
        #expect(watcher.captureCurrentFocusedSnapshot() == nil)
        #expect(scheduler.runNext())
        #expect(scheduler.runNext())
        ax.focusedByPID[secureApp.pid] = passwordField
        #expect(scheduler.runNext())
        #expect(ax.manualAXCallLog == ["probe", "enable", "readFocus"])
        #expect(observation.observed.isEmpty)
        #expect(passwordField.valueReadCount == 0)
        #expect(scheduler.pendingCount == 0)
    }

    @Test("Stop and deinit cancel a running retry loop")
    func stopAndDeinitCancelLoop() {
        let scheduler = FakeFocusRetryScheduler()
        let workspace = FakeWorkspace()
        let ax = FakeAXBridge()
        let observation = FakeAXObservation()
        let electronApp = AXAppIdentity(pid: 5201, bundleID: "com.example.ElectronStop")
        ax.manualAccessibilityByPID[electronApp.pid] = false
        workspace.frontmost = electronApp

        var watcher: AccessibilityWatcher? = AccessibilityWatcher(
            workspace: workspace,
            ax: ax,
            observation: observation,
            pasteboard: FakeScopedPasteboard(),
            focusRetryMaxAttempts: 5,
            focusRetryDelay: 0.1,
            focusRetryScheduler: { delay, action in scheduler.schedule(delay: delay, action: action) }
        )
        watcher?.start()
        #expect(scheduler.pendingCount == 1)

        watcher?.stop()
        #expect(scheduler.pendingCount == 0)
        #expect(scheduler.cancelledCount == 1)

        watcher?.start()
        #expect(scheduler.pendingCount == 1)

        watcher = nil
        #expect(scheduler.pendingCount == 0)
        #expect(scheduler.cancelledCount == 2)
    }

    @Test("SystemAXBridge sets 0.05 s timeout on all three manual AX calls and 0.3 s on default focus read")
    func systemAXBridgeRecordsActualTimeouts() {
        struct CallRecord: Equatable {
            let operation: String
            let attribute: String
            let timeout: Float?
        }
        var records: [CallRecord] = []
        var activeTimeout: Float?
        var nextCopyResult: (AXError, CFTypeRef?) = (.noValue, nil)
        var nextSetResult: AXError = .success

        let bridge = SystemAXBridge(
            appCalls: SystemAXBridge.AppElementCalls(
                setMessagingTimeout: { _, timeout in
                    activeTimeout = timeout
                },
                copyAttributeValue: { _, attribute in
                    records.append(
                        CallRecord(operation: "copy", attribute: attribute as String, timeout: activeTimeout)
                    )
                    activeTimeout = nil
                    return nextCopyResult
                },
                setAttributeValue: { _, attribute, _ in
                    records.append(
                        CallRecord(operation: "set", attribute: attribute as String, timeout: activeTimeout)
                    )
                    activeTimeout = nil
                    return nextSetResult
                }
            )
        )

        #expect(bridge.focusedElement(pid: 9999) == nil)
        nextCopyResult = (.cannotComplete, nil)
        if case .cannotComplete = bridge.retryFocusedElement(pid: 9999) {
        } else {
            Issue.record("Expected retryFocusedElement to return .cannotComplete")
        }
        nextCopyResult = (.success, kCFBooleanFalse)
        #expect(bridge.manualAccessibilityState(pid: 9999) == .disabled)
        nextSetResult = .success
        #expect(bridge.enableManualAccessibility(pid: 9999) == .succeeded)

        #expect(
            records == [
                CallRecord(operation: "copy", attribute: kAXFocusedUIElementAttribute as String, timeout: 0.3),
                CallRecord(operation: "copy", attribute: kAXFocusedUIElementAttribute as String, timeout: 0.05),
                CallRecord(operation: "copy", attribute: "AXManualAccessibility", timeout: 0.05),
                CallRecord(operation: "set", attribute: "AXManualAccessibility", timeout: 0.05),
            ]
        )

        // Probe and enable map AXError outcomes accurately.
        nextCopyResult = (.success, kCFBooleanTrue)
        #expect(bridge.manualAccessibilityState(pid: 9999) == .enabled)
        nextCopyResult = (.cannotComplete, nil)
        #expect(bridge.manualAccessibilityState(pid: 9999) == .cannotComplete)
        nextCopyResult = (.attributeUnsupported, nil)
        #expect(bridge.manualAccessibilityState(pid: 9999) == .unsupported)
        nextCopyResult = (.noValue, nil)
        #expect(bridge.manualAccessibilityState(pid: 9999) == .unsupported)
        nextSetResult = .cannotComplete
        #expect(bridge.enableManualAccessibility(pid: 9999) == .cannotComplete)
        nextSetResult = .attributeUnsupported
        #expect(bridge.enableManualAccessibility(pid: 9999) == .failed)
    }
}
