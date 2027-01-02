import AppKit
import Foundation
import ReedCore

@testable import ReedKit

final class FakeAXElement: AXElementToken {
    let id: String
    var metadata: AXFieldMetadata
    var value: String
    var selection: NSRange
    var frame: CGRect?
    var boundsProvider: ((NSRange) -> CGRect?)?
    var valueReadCount = 0
    var selectionReadCount = 0
    var metadataReadCount = 0
    var setValueCalls: [String] = []
    var selectedRangeCalls: [NSRange] = []
    var selectedTextCalls: [String] = []
    var boundsQueries: [NSRange] = []
    var setValueSucceeds = true
    var setValueIgnoresWrite = false
    var setValueTransform: ((String) -> String)?
    var setSelectedRangeSucceeds = true
    var setSelectedTextSucceeds = true
    var setSelectedTextFailureOnCall: Int?
    var selectionOffsetDelta: Int = 0
    var selectedTextNoOp = false
    var setSelectedTextIgnoresWrite = false
    var selectedTextOverride: String?
    var selectionSettleReads = 0
    var valueSettleReads = 0
    var staleSelection: NSRange?
    var selectionSettleReadsRemaining = 0
    var staleValue: String?
    var valueSettleReadsRemaining = 0

    init(
        id: String,
        metadata: AXFieldMetadata = AXFieldMetadata(
            role: "AXTextArea",
            subrole: nil,
            placeholder: nil,
            title: nil,
            help: nil,
            description: nil
        ),
        value: String = "",
        selection: NSRange? = nil,
        frame: CGRect? = nil
    ) {
        self.id = id
        self.metadata = metadata
        self.value = value
        self.selection = selection ?? NSRange(location: (value as NSString).length, length: 0)
        self.frame = frame
    }

    func isSameElement(as other: any AXElementToken) -> Bool {
        guard let other = other as? FakeAXElement else { return false }
        return other.id == id
    }

    var elementHash: Int {
        id.hashValue
    }
}

final class FakeAXBridge: AXBridge {
    var settlePollInterval: TimeInterval = 0
    var settleMaxAttempts = 1
    var pasteSettleMaxAttempts = 1
    var focusedByPID: [pid_t: FakeAXElement] = [:]
    var onFieldMutated: ((FakeAXElement, String) -> Void)?
    var boundsFailures: Set<String> = []
    var pasteMenuHandler: ((pid_t) -> Bool)?
    var deleteMenuHandler: ((pid_t) -> Bool)?
    var performPasteMenuActionCalls: [pid_t] = []
    var performDeleteMenuActionCalls: [pid_t] = []

    func focusedElement(pid: pid_t) -> (any AXElementToken)? {
        focusedByPID[pid]
    }

    func metadata(of element: any AXElementToken) -> AXFieldMetadata {
        guard let element = element as? FakeAXElement else {
            return AXFieldMetadata(
                role: nil,
                subrole: nil,
                placeholder: nil,
                title: nil,
                help: nil,
                description: nil
            )
        }
        element.metadataReadCount += 1
        return element.metadata
    }

    func readValue(of element: any AXElementToken) -> String? {
        guard let element = element as? FakeAXElement else { return nil }
        element.valueReadCount += 1
        if element.valueSettleReadsRemaining > 0 {
            element.valueSettleReadsRemaining -= 1
            return element.staleValue ?? element.value
        }
        return element.value
    }

    func readSelection(of element: any AXElementToken) -> NSRange? {
        guard let element = element as? FakeAXElement else { return nil }
        element.selectionReadCount += 1
        if element.selectionSettleReadsRemaining > 0 {
            element.selectionSettleReadsRemaining -= 1
            return element.staleSelection ?? element.selection
        }
        return element.selection
    }

    func readSelectedText(of element: any AXElementToken) -> String? {
        guard let element = element as? FakeAXElement else { return nil }
        if let override = element.selectedTextOverride { return override }
        if element.selection.length == 0 { return "" }
        let text = element.value as NSString
        let start = element.selection.location + element.selectionOffsetDelta
        let length = element.selection.length
        guard start >= 0, length >= 0, start + length <= text.length else { return "" }
        return text.substring(with: NSRange(location: start, length: length))
    }

    func readFrame(of element: any AXElementToken) -> CGRect? {
        (element as? FakeAXElement)?.frame
    }

    func boundsForRange(_ range: NSRange, of element: any AXElementToken) -> CGRect? {
        guard let element = element as? FakeAXElement else { return nil }
        element.boundsQueries.append(range)
        if boundsFailures.contains("\(range.location):\(range.length)") { return nil }
        if let provider = element.boundsProvider { return provider(range) }
        return CGRect(x: CGFloat(range.location), y: 100, width: CGFloat(max(range.length, 1)), height: 18)
    }

    func setValue(_ value: String, on element: any AXElementToken) -> Bool {
        guard let element = element as? FakeAXElement else { return false }
        element.setValueCalls.append(value)
        guard element.setValueSucceeds else { return false }
        if element.setValueIgnoresWrite { return true }
        let previous = element.value
        element.value = element.setValueTransform?(value) ?? value
        if element.valueSettleReads > 0 {
            element.staleValue = previous
            element.valueSettleReadsRemaining = element.valueSettleReads
        }
        onFieldMutated?(element, kAXValueChangedNotification as String)
        return true
    }

    func setSelectedRange(_ range: NSRange, on element: any AXElementToken) -> Bool {
        guard let element = element as? FakeAXElement else { return false }
        element.selectedRangeCalls.append(range)
        guard element.setSelectedRangeSucceeds else { return false }
        let length = (element.value as NSString).length
        guard range.location >= 0, range.length >= 0, range.location + range.length <= length else {
            return false
        }
        let previous = element.selection
        let changed = previous != range
        if changed && element.selectionSettleReads > 0 {
            element.staleSelection = previous
            element.selectionSettleReadsRemaining = element.selectionSettleReads
        }
        element.selection = range
        if changed {
            onFieldMutated?(element, kAXSelectedTextChangedNotification as String)
        }
        return true
    }

    func setSelectedText(_ text: String, on element: any AXElementToken) -> Bool {
        guard let element = element as? FakeAXElement else { return false }
        element.selectedTextCalls.append(text)
        if let failureCall = element.setSelectedTextFailureOnCall,
            element.selectedTextCalls.count == failureCall
        {
            return false
        }
        guard element.setSelectedTextSucceeds else { return false }
        if element.selectedTextNoOp || element.setSelectedTextIgnoresWrite { return true }
        let previous = element.value
        let mutable = NSMutableString(string: previous)
        let range = NSRange(
            location: element.selection.location + element.selectionOffsetDelta,
            length: element.selection.length
        )
        guard range.location >= 0, range.length >= 0, range.location + range.length <= mutable.length else {
            return false
        }
        mutable.replaceCharacters(in: range, with: text)
        element.value = mutable as String
        if element.valueSettleReads > 0 {
            element.staleValue = previous
            element.valueSettleReadsRemaining = element.valueSettleReads
        }
        let caretLocation = range.location + (text as NSString).length - element.selectionOffsetDelta
        element.selection = NSRange(location: min(mutable.length, max(0, caretLocation)), length: 0)
        onFieldMutated?(element, kAXValueChangedNotification as String)
        return true
    }

    func performPasteMenuAction(for pid: pid_t) -> Bool {
        performPasteMenuActionCalls.append(pid)
        return pasteMenuHandler?(pid) ?? false
    }

    func performDeleteMenuAction(for pid: pid_t) -> Bool {
        performDeleteMenuActionCalls.append(pid)
        return deleteMenuHandler?(pid) ?? false
    }

    @discardableResult
    func replaceSelection(of element: FakeAXElement, with text: String) -> Bool {
        let previous = element.value
        let mutable = NSMutableString(string: previous)
        let range = NSRange(
            location: element.selection.location + element.selectionOffsetDelta,
            length: element.selection.length
        )
        guard range.location >= 0, range.length >= 0, range.location + range.length <= mutable.length else {
            return false
        }
        mutable.replaceCharacters(in: range, with: text)
        element.value = mutable as String
        if element.valueSettleReads > 0 {
            element.staleValue = previous
            element.valueSettleReadsRemaining = element.valueSettleReads
        }
        let caretLocation = range.location + (text as NSString).length - element.selectionOffsetDelta
        element.selection = NSRange(location: min(mutable.length, max(0, caretLocation)), length: 0)
        onFieldMutated?(element, kAXValueChangedNotification as String)
        return true
    }

    func installLexicalMenuHandlers(pasteboard: FakeScopedPasteboard) {
        pasteMenuHandler = { [weak self, weak pasteboard] pid in
            guard let self, let pasteboard, let element = self.focusedByPID[pid],
                let text = pasteboard.currentString
            else {
                return false
            }
            return self.replaceSelection(of: element, with: text)
        }
        deleteMenuHandler = { [weak self] pid in
            guard let self, let element = self.focusedByPID[pid] else { return false }
            return self.replaceSelection(of: element, with: "")
        }
    }
}

final class FakeScopedPasteboard: ScopedPasteboard {
    static let stringType = NSPasteboard.PasteboardType.string.rawValue
    static let transientType = "org.nspasteboard.TransientType"
    static let autoGeneratedType = "org.nspasteboard.AutoGeneratedType"

    private(set) var items: [PasteboardItemSnapshot]
    private(set) var snapshotCount = 0
    private(set) var transientWrites: [String] = []
    private(set) var restoreCount = 0
    private(set) var rejectedRestoreCount = 0
    private(set) var changeCount = 0
    private(set) var lastWrittenTypes: [String] = []

    init(initialString: String? = nil) {
        if let initialString {
            items = [
                PasteboardItemSnapshot(
                    entries: [
                        (type: Self.stringType, data: Data(initialString.utf8))
                    ]
                )
            ]
        } else {
            items = []
        }
    }

    var currentString: String? {
        for item in items {
            for entry in item.entries where entry.type == Self.stringType {
                if let value = String(data: entry.data, encoding: .utf8) {
                    return value
                }
            }
        }
        return nil
    }

    func snapshot() -> PasteboardSnapshot {
        snapshotCount += 1
        let saved = items.map { item in
            PasteboardItemSnapshot(entries: item.entries.map { (type: $0.type, data: $0.data) })
        }
        return PasteboardSnapshot(items: saved)
    }

    @discardableResult
    func writeTransientString(_ text: String) -> Int {
        transientWrites.append(text)
        changeCount += 1
        lastWrittenTypes = [Self.stringType, Self.transientType, Self.autoGeneratedType]
        items = [
            PasteboardItemSnapshot(
                entries: [
                    (type: Self.stringType, data: Data(text.utf8)),
                    (type: Self.transientType, data: Data()),
                    (type: Self.autoGeneratedType, data: Data()),
                ]
            )
        ]
        return changeCount
    }

    func restore(_ snapshot: PasteboardSnapshot, expectedChangeCount: Int?) {
        if let expectedChangeCount, changeCount != expectedChangeCount {
            rejectedRestoreCount += 1
            return
        }
        restoreCount += 1
        changeCount += 1
        items = snapshot.items
        lastWrittenTypes = []
    }
}

final class FakeAXObservation: AXObservationBridge {
    var onFocusChanged: (() -> Void)?
    var onElementNotification: ((any AXElementToken, String) -> Void)?
    var attachSucceeds = true
    var attachedPID: pid_t?
    var observed: [FakeAXElement] = []
    var detachCount = 0

    func attach(pid: pid_t) -> Bool {
        guard attachSucceeds else { return false }
        attachedPID = pid
        return true
    }

    func detach() {
        if attachedPID != nil {
            detachCount += 1
        }
        attachedPID = nil
        observed = []
    }

    func observe(element: any AXElementToken) {
        guard let element = element as? FakeAXElement else { return }
        if !observed.contains(where: { $0.isSameElement(as: element) }) {
            observed.append(element)
        }
    }

    func unobserve(element: any AXElementToken) {
        observed.removeAll { $0.isSameElement(as: element) }
    }

    func triggerFocusChanged() {
        onFocusChanged?()
    }

    func triggerElement(_ element: FakeAXElement, _ notification: String) {
        onElementNotification?(element, notification)
    }
}

final class FakeWorkspace: AXWorkspaceBridge {
    var trusted = true
    var frontmost: AXAppIdentity?
    var activationHandler: ((AXAppIdentity?) -> Void)?
    var observeActivationCount = 0
    var stopObservingCount = 0

    var isAccessibilityTrusted: Bool {
        trusted
    }

    func frontmostApplication() -> AXAppIdentity? {
        frontmost
    }

    func observeActivation(_ handler: @escaping (AXAppIdentity?) -> Void) {
        observeActivationCount += 1
        activationHandler = handler
    }

    func stopObservingActivation() {
        stopObservingCount += 1
        activationHandler = nil
    }

    func activate(_ identity: AXAppIdentity?) {
        frontmost = identity
        activationHandler?(identity)
    }
}

func makeFakeWatcher(
    policyProvider: @escaping () -> ExclusionPolicy = { ExclusionPolicy() },
    pasteboard: any ScopedPasteboard = FakeScopedPasteboard()
) -> (
    watcher: AccessibilityWatcher,
    workspace: FakeWorkspace,
    ax: FakeAXBridge,
    observation: FakeAXObservation
) {
    let workspace = FakeWorkspace()
    let ax = FakeAXBridge()
    let observation = FakeAXObservation()
    let watcher = AccessibilityWatcher(
        policyProvider: policyProvider,
        workspace: workspace,
        ax: ax,
        observation: observation,
        pasteboard: pasteboard
    )
    return (watcher, workspace, ax, observation)
}
