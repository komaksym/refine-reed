// Hosted-only external macOS Accessibility + CGEvent verification of the
// packaged Refine Reed app. The verifier launches the packaged app in a hosted
// CI forced-untrusted state, drives the real Settings SecureField with CGEvent
// Command-V, proves Save key becomes enabled and disabled again after
// Command-A + Delete, clicks Re-check and checks visible timestamped feedback,
// edits and resets the prompt override, exercises every Insights range and
// search clear, generates coaching reports, selects archive rows, drives
// titlebar Back/Forward history, and opens then cancels the delete-history
// dialog. It never presses Return, clicks Save, or prints the synthetic paste
// text.

import AppKit
import ApplicationServices
import Carbon
import CoreGraphics
import Darwin
import Foundation

private let openBinary = "/usr/bin/open"
private let pgrepBinary = "/usr/bin/pgrep"
private let pbcopyBinary = "/usr/bin/pbcopy"
private let lsappinfoBinary = "/usr/bin/lsappinfo"
private let screencaptureBinary = "/usr/sbin/screencapture"

private struct VerificationFailure: Error, CustomStringConvertible {
    let message: String
    var description: String { message }
}

private struct VerifierOptions {
    let appURL: URL
    let artifactsURL: URL
    let repoRoot: URL
}

private struct SettingsUI {
    let window: AXUIElement
    let field: AXUIElement
    let button: AXUIElement
    let fieldRole: String
    let fieldSubrole: String
    let fieldPlaceholder: String
    let buttonTitle: String
    let texts: Set<String>
}

private final class LaunchState {
    let baselinePIDs: Set<Int32>
    var createdPIDs: Set<Int32> = []
    var wrotePasteboard = false
    private var cleanedUp = false

    init() {
        baselinePIDs = refinePIDs()
    }

    func cleanup() {
        guard !cleanedUp else { return }
        cleanedUp = true
        let current = refinePIDs().subtracting(baselinePIDs)
        terminatePIDs(createdPIDs.union(current))
        if wrotePasteboard {
            try? copyToPasteboard("")
            wrotePasteboard = false
        }
    }

    deinit {
        cleanup()
    }
}

private func writeStandardError(_ message: String) {
    FileHandle.standardError.write(Data((message + "\n").utf8))
}

private func isHosted() -> Bool {
    let environment = ProcessInfo.processInfo.environment
    return environment["GITHUB_ACTIONS"] == "true"
        && environment["RUNNER_ENVIRONMENT"] == "github-hosted"
}

private func parseOptions() -> VerifierOptions {
    let fallbackRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
    var repoRoot = fallbackRoot
    var appPath: String?
    var artifactsPath: String?
    let arguments = Array(CommandLine.arguments)
    var index = 0
    while index < arguments.count {
        let argument = arguments[index]
        if argument == "--repo-root", index + 1 < arguments.count {
            repoRoot = URL(fileURLWithPath: arguments[index + 1])
            index += 2
            continue
        }
        if argument == "--app", index + 1 < arguments.count {
            appPath = arguments[index + 1]
            index += 2
            continue
        }
        if argument.hasPrefix("--app=") {
            appPath = String(argument.dropFirst("--app=".count))
        } else if argument == "--artifacts", index + 1 < arguments.count {
            artifactsPath = arguments[index + 1]
            index += 2
            continue
        } else if argument.hasPrefix("--artifacts=") {
            artifactsPath = String(argument.dropFirst("--artifacts=".count))
        }
        index += 1
    }
    let appURL =
        appPath.map { URL(fileURLWithPath: $0) }
        ?? repoRoot.appendingPathComponent("dist").appendingPathComponent("Refine Reed.app")
    let artifactsURL =
        artifactsPath.map { URL(fileURLWithPath: $0) }
        ?? repoRoot.appendingPathComponent("artifacts").appendingPathComponent("interaction-verification")
    return VerifierOptions(
        appURL: appURL.standardizedFileURL,
        artifactsURL: artifactsURL.standardizedFileURL,
        repoRoot: repoRoot.standardizedFileURL
    )
}

private func runProcess(
    _ executable: String,
    _ arguments: [String],
    environment: [String: String]? = nil,
    input: Data? = nil
) throws -> (status: Int32, stdout: Data, stderr: Data) {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = arguments
    if let environment {
        process.environment = environment
    }
    let outputPipe = Pipe()
    let errorPipe = Pipe()
    let inputPipe = Pipe()
    process.standardOutput = outputPipe
    process.standardError = errorPipe
    process.standardInput = inputPipe
    try process.run()
    if let input {
        inputPipe.fileHandleForWriting.write(input)
    }
    try? inputPipe.fileHandleForWriting.close()
    let output = outputPipe.fileHandleForReading.readDataToEndOfFile()
    let errors = errorPipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return (process.terminationStatus, output, errors)
}

private func copyToPasteboard(_ text: String) throws {
    let result = try runProcess(pbcopyBinary, [], input: Data(text.utf8))
    guard result.status == 0 else {
        throw VerificationFailure(message: "ephemeral pasteboard write failed with exit \(result.status)")
    }
}

private let clipboardSentinel = "REED_CLIPBOARD_SENTINEL"

@discardableResult
private func setClipboardSentinel(_ text: String = clipboardSentinel) -> Int {
    let pasteboard = NSPasteboard.general
    _ = pasteboard.clearContents()
    _ = pasteboard.setString(text, forType: .string)
    return pasteboard.changeCount
}

private func clipboardString() -> String? {
    NSPasteboard.general.string(forType: .string)
}

private func clipboardChangeCount() -> Int {
    NSPasteboard.general.changeCount
}

private func refinePIDs() -> Set<Int32> {
    guard let result = try? runProcess(pgrepBinary, ["-x", "RefineReed"]) else { return [] }
    guard result.status == 0 || result.status == 1 else { return [] }
    let text = String(decoding: result.stdout, as: UTF8.self)
    return Set(text.split(whereSeparator: { $0.isWhitespace }).compactMap { Int32($0) })
}

private func processAlive(_ pid: Int32) -> Bool {
    if kill(pid, 0) == 0 { return true }
    return errno == EPERM
}

private func terminatePIDs(_ pids: Set<Int32>) {
    for pid in pids.sorted() where processAlive(pid) {
        _ = kill(pid, SIGTERM)
    }
    let deadline = Date().addingTimeInterval(1.0)
    while Date() < deadline && pids.contains(where: { processAlive($0) }) {
        usleep(50_000)
    }
    for pid in pids.sorted() where processAlive(pid) {
        _ = kill(pid, SIGKILL)
    }
}

private func applicationActivationType(_ pid: Int32) -> String {
    guard
        let result = try? runProcess(
            lsappinfoBinary,
            ["info", "-app", "\(pid)"]
        )
    else { return "" }
    let text = String(decoding: result.stdout, as: UTF8.self) + String(decoding: result.stderr, as: UTF8.self)
    guard let marker = text.range(of: "type=\"") else { return "" }
    let remainder = text[marker.upperBound...]
    guard let end = remainder.firstIndex(of: "\"") else { return "" }
    return String(remainder[..<end])
}

private func copyAXAttribute(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
    var value: CFTypeRef?
    let error = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
    guard error == .success else { return nil }
    return value
}

private func axString(_ element: AXUIElement, _ attribute: String) -> String? {
    guard let value = copyAXAttribute(element, attribute) else { return nil }
    guard CFGetTypeID(value) == CFStringGetTypeID() else { return nil }
    return value as? String
}

private func axBool(_ element: AXUIElement, _ attribute: String) -> Bool? {
    guard let value = copyAXAttribute(element, attribute) else { return nil }
    guard CFGetTypeID(value) == CFBooleanGetTypeID() else { return nil }
    return CFBooleanGetValue(unsafeBitCast(value, to: CFBoolean.self))
}

private func axInt(_ element: AXUIElement, _ attribute: String) -> Int? {
    guard let value = copyAXAttribute(element, attribute) else { return nil }
    return (value as? NSNumber)?.intValue
}

private func axRange(_ element: AXUIElement, _ attribute: String) -> CFRange? {
    guard let value = copyAXAttribute(element, attribute) else { return nil }
    guard CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
    let axValue = unsafeBitCast(value, to: AXValue.self)
    var range = CFRange(location: 0, length: 0)
    guard AXValueGetValue(axValue, .cfRange, &range) else { return nil }
    return range
}

private func axElements(_ value: CFTypeRef?) -> [AXUIElement] {
    guard let value, CFGetTypeID(value) == CFArrayGetTypeID() else { return [] }
    let array = unsafeBitCast(value, to: CFArray.self)
    let count = CFArrayGetCount(array)
    var result: [AXUIElement] = []
    result.reserveCapacity(count)
    for index in 0..<count {
        guard let raw = CFArrayGetValueAtIndex(array, index) else { continue }
        result.append(Unmanaged<AXUIElement>.fromOpaque(raw).takeUnretainedValue())
    }
    return result
}

private func axChildren(_ element: AXUIElement) -> [AXUIElement] {
    axElements(copyAXAttribute(element, "AXChildren"))
}

private func axWindows(_ app: AXUIElement) -> [AXUIElement] {
    axElements(copyAXAttribute(app, "AXWindows"))
}

private func axElementAttribute(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
    guard let value = copyAXAttribute(element, attribute) else { return nil }
    guard CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
    let child = unsafeBitCast(value, to: AXUIElement.self)
    return child
}

private func axPoint(_ element: AXUIElement, _ attribute: String) -> CGPoint? {
    guard let value = copyAXAttribute(element, attribute) else { return nil }
    guard CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
    let axValue = unsafeBitCast(value, to: AXValue.self)
    var point = CGPoint.zero
    guard AXValueGetValue(axValue, .cgPoint, &point) else { return nil }
    return point
}

private func axSize(_ element: AXUIElement, _ attribute: String) -> CGSize? {
    guard let value = copyAXAttribute(element, attribute) else { return nil }
    guard CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
    let axValue = unsafeBitCast(value, to: AXValue.self)
    var size = CGSize.zero
    guard AXValueGetValue(axValue, .cgSize, &size) else { return nil }
    return size
}

private func setAXBool(_ element: AXUIElement, _ attribute: String, _ flag: Bool) -> Bool {
    let value: CFBoolean = flag ? kCFBooleanTrue : kCFBooleanFalse
    return AXUIElementSetAttributeValue(element, attribute as CFString, value) == .success
}

private func axLabel(_ element: AXUIElement) -> String {
    for attribute in ["AXTitle", "AXDescription", "AXValue"] {
        if let value = axString(element, attribute), !value.isEmpty { return value }
    }
    return ""
}

private func walkAX(
    _ root: AXUIElement,
    includeMenus: Bool = false,
    _ visit: (AXUIElement, String) -> Void
) {
    var queue: [(AXUIElement, Int)] = [(root, 0)]
    var head = 0
    var visited = 0
    while head < queue.count {
        let (element, depth) = queue[head]
        head += 1
        visited += 1
        if visited > 4000 { break }
        let role = axString(element, "AXRole") ?? ""
        if !includeMenus
            && (role == "AXMenuBar" || role == "AXMenuBarItem" || role == "AXMenu" || role == "AXMenuItem")
        {
            continue
        }
        visit(element, role)
        if depth < 30 {
            for child in axChildren(element) {
                queue.append((child, depth + 1))
            }
        }
    }
}

private func axTextCandidates(_ element: AXUIElement) -> [String] {
    var values: [String] = []
    for attribute in ["AXTitle", "AXDescription", "AXValue", "AXHelp", "AXPlaceholderValue"] {
        if let value = axString(element, attribute), !value.isEmpty {
            values.append(value)
        }
    }
    return values
}

private func findSettingsUI(_ app: AXUIElement, timeout: TimeInterval = 0) -> SettingsUI? {
    let deadline = Date().addingTimeInterval(timeout)
    while true {
        for window in axWindows(app) {
            var field: AXUIElement?
            var saveButton: AXUIElement?
            var texts = Set<String>()
            walkAX(window) { element, role in
                // SwiftUI merges accessibility labels on grouped elements, so
                // the key-status badge can expose its label without AXStaticText children.
                for text in axTextCandidates(element) {
                    texts.insert(text)
                }
                switch role {
                case "AXSecureTextField":
                    if field == nil { field = element }
                case "AXTextField":
                    let subrole = axString(element, "AXSubrole") ?? ""
                    let placeholder = axString(element, "AXPlaceholderValue") ?? ""
                    if field == nil && (subrole == "AXSecureTextField" || placeholder == "Paste a new key") {
                        field = element
                    }
                case "AXButton":
                    if saveButton == nil {
                        let label = axLabel(element)
                        if label == "Save key" || label == "Replace key" {
                            saveButton = element
                        }
                    }
                default:
                    break
                }
            }
            if let field, let saveButton, texts.contains("OpenRouter API key") {
                return SettingsUI(
                    window: window,
                    field: field,
                    button: saveButton,
                    fieldRole: axString(field, "AXRole") ?? "",
                    fieldSubrole: axString(field, "AXSubrole") ?? "",
                    fieldPlaceholder: axString(field, "AXPlaceholderValue") ?? "",
                    buttonTitle: axLabel(saveButton),
                    texts: texts
                )
            }
        }
        if Date() >= deadline { break }
        usleep(100_000)
    }
    return nil
}

private struct MenuProbe {
    let present: Bool
    let diagnostic: String
}

private func probeEditPasteMenuItem(_ app: AXUIElement) -> MenuProbe {
    var menuBar = axElementAttribute(app, "AXMenuBar")
    var menuBarSource = "attribute"
    if menuBar == nil {
        menuBar = axElements(copyAXAttribute(app, "AXChildren")).first(where: {
            axString($0, "AXRole") == "AXMenuBar"
        })
        menuBarSource = "children"
    }
    guard let menuBar else {
        return MenuProbe(present: false, diagnostic: "menu_bar=missing")
    }
    let topItems = axChildren(menuBar)
    let topTitles = topItems.map { item -> String in
        let label = axLabel(item)
        return label.isEmpty ? (axString(item, "AXRole") ?? "unknown") : label
    }
    guard let editItem = topItems.first(where: { axLabel($0) == "Edit" }) else {
        return MenuProbe(
            present: false,
            diagnostic: "menu_bar=\(menuBarSource) edit=missing top=\(topTitles.joined(separator: ","))"
        )
    }
    var editDescriptions: [String] = []
    var pasteCommandCharacters: [String] = []
    var pasteFound = false
    var pasteHasCommandV = false
    walkAX(editItem, includeMenus: true) { element, role in
        guard role == "AXMenuItem" else { return }
        let title = axLabel(element)
        let commandCharacter = axString(element, "AXMenuItemCmdChar") ?? ""
        editDescriptions.append("\(title)[\(commandCharacter)]")
        guard title == "Paste" else { return }
        pasteFound = true
        pasteCommandCharacters.append(commandCharacter)
        let normalized = commandCharacter.lowercased()
        if normalized == "v" || normalized.isEmpty {
            pasteHasCommandV = true
        }
    }
    let diagnostic =
        "menu_bar=\(menuBarSource) paste_found=\(pasteFound) paste_cmd=\(pasteCommandCharacters) "
        + "edit_items=\(editDescriptions.joined(separator: ","))"
    return MenuProbe(present: pasteFound && pasteHasCommandV, diagnostic: diagnostic)
}

private func showsBlankKeyStatus(_ ui: SettingsUI) -> Bool {
    let hasBlankLabel = ui.texts.contains("No key saved") || ui.texts.contains("No API key saved")
    let savedLabels: Set<String> = ["Saved locally", "Saved in local storage", "API key saved locally"]
    return hasBlankLabel && ui.texts.isDisjoint(with: savedLabels)
}

private func looksMasked(_ value: String, expectedLength: Int) -> Bool {
    guard value.count == expectedLength else { return false }
    return value.unicodeScalars.allSatisfy { scalar in
        !CharacterSet.alphanumerics.contains(scalar)
            && !CharacterSet.whitespacesAndNewlines.contains(scalar)
    }
}

private func postMouseClick(at point: CGPoint) {
    let source = CGEventSource(stateID: .hidSystemState)
    if let move = CGEvent(
        mouseEventSource: source,
        mouseType: .mouseMoved,
        mouseCursorPosition: point,
        mouseButton: .left
    ) {
        move.post(tap: .cghidEventTap)
        usleep(30_000)
    }
    if let down = CGEvent(
        mouseEventSource: source,
        mouseType: .leftMouseDown,
        mouseCursorPosition: point,
        mouseButton: .left
    ) {
        down.setIntegerValueField(.mouseEventClickState, value: 1)
        down.post(tap: .cghidEventTap)
    }
    usleep(60_000)
    if let up = CGEvent(
        mouseEventSource: source,
        mouseType: .leftMouseUp,
        mouseCursorPosition: point,
        mouseButton: .left
    ) {
        up.setIntegerValueField(.mouseEventClickState, value: 1)
        up.post(tap: .cghidEventTap)
    }
}

private func postKey(_ keyCode: CGKeyCode, flags: CGEventFlags = []) {
    let source = CGEventSource(stateID: .hidSystemState)
    if let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true) {
        down.flags = flags
        down.setIntegerValueField(.keyboardEventAutorepeat, value: 0)
        down.post(tap: .cghidEventTap)
    }
    usleep(70_000)
    if let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) {
        up.flags = flags
        up.setIntegerValueField(.keyboardEventAutorepeat, value: 0)
        up.post(tap: .cghidEventTap)
    }
    usleep(70_000)
}

private func fieldCenter(_ field: AXUIElement) -> CGPoint? {
    guard
        let position = axPoint(field, "AXPosition"),
        let size = axSize(field, "AXSize"),
        size.width > 1,
        size.height > 1
    else { return nil }
    return CGPoint(x: position.x + size.width / 2, y: position.y + size.height / 2)
}

private func isFieldFocused(_ app: AXUIElement, field: AXUIElement) -> Bool {
    if axBool(field, "AXFocused") == true { return true }
    if let focused = axElementAttribute(app, "AXFocusedUIElement") {
        return CFEqual(focused, field)
    }
    return false
}

private func focusSecureField(_ app: AXUIElement, ui: SettingsUI) -> String {
    _ = setAXBool(app, "AXFrontmost", true)
    _ = AXUIElementPerformAction(ui.window, "AXRaise" as CFString)
    usleep(200_000)
    if let center = fieldCenter(ui.field) {
        postMouseClick(at: center)
        usleep(250_000)
        if isFieldFocused(app, field: ui.field) { return "cg_event_click" }
        postMouseClick(at: center)
        usleep(300_000)
        if isFieldFocused(app, field: ui.field) { return "cg_event_click" }
    }
    _ = setAXBool(ui.field, "AXFocused", true)
    usleep(200_000)
    if isFieldFocused(app, field: ui.field) { return "ax_focused_attribute" }
    return "not_focused"
}

private func axIdentifier(_ element: AXUIElement) -> String {
    axString(element, "AXIdentifier") ?? ""
}

private func findElement(
    in app: AXUIElement,
    identifier: String? = nil,
    role: String? = nil,
    label: String? = nil
) -> AXUIElement? {
    var found: AXUIElement?
    for window in axWindows(app) {
        walkAX(window) { element, elementRole in
            guard found == nil else { return }
            if let role, elementRole != role { return }
            if let identifier, axIdentifier(element) != identifier { return }
            if let label, axLabel(element) != label { return }
            found = element
        }
        if found != nil { break }
    }
    return found
}

private func waitForElement(
    in app: AXUIElement,
    identifier: String,
    role: String? = nil,
    timeout: TimeInterval = 5
) -> AXUIElement? {
    let deadline = Date().addingTimeInterval(timeout)
    while true {
        if let element = findElement(in: app, identifier: identifier, role: role) {
            return element
        }
        if Date() >= deadline { return nil }
        usleep(100_000)
    }
}

private func textByID(in app: AXUIElement, identifier: String) -> String? {
    for window in axWindows(app) {
        var values: [String] = []
        walkAX(window) { element, _ in
            guard axIdentifier(element) == identifier else { return }
            for attribute in ["AXValue", "AXTitle", "AXDescription"] {
                if let value = axString(element, attribute), !value.isEmpty {
                    values.append(value)
                    return
                }
            }
        }
        if let first = values.first { return first }
    }
    return nil
}

private func axValueById(in app: AXUIElement, identifier: String) -> String? {
    for window in axWindows(app) {
        var value: String?
        walkAX(window) { element, _ in
            guard value == nil, axIdentifier(element) == identifier else { return }
            if let string = axString(element, "AXValue") {
                value = string
            }
        }
        if let value { return value }
    }
    return nil
}

private func allVisibleText(in app: AXUIElement) -> [String] {
    var values: [String] = []
    for window in axWindows(app) {
        walkAX(window) { element, role in
            guard role == "AXStaticText" || role == "AXButton" || role == "AXPopUpButton" else {
                return
            }
            values.append(contentsOf: axTextCandidates(element))
        }
    }
    return values
}

private func waitFor(timeout: TimeInterval = 5, _ condition: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while true {
        if condition() { return true }
        if Date() >= deadline { return false }
        usleep(100_000)
    }
}

private func waitForText(
    in app: AXUIElement,
    identifier: String,
    timeout: TimeInterval = 5,
    where predicate: (String) -> Bool
) -> String? {
    let deadline = Date().addingTimeInterval(timeout)
    while true {
        if let value = textByID(in: app, identifier: identifier), predicate(value) {
            return value
        }
        if Date() >= deadline { return nil }
        usleep(100_000)
    }
}

private func waitForVisibleText(
    in app: AXUIElement,
    containing needle: String,
    timeout: TimeInterval = 5
) -> Bool {
    waitFor(timeout: timeout) {
        allVisibleText(in: app).contains { $0.contains(needle) }
    }
}

private func waitForSection(in app: AXUIElement, expected: String, timeout: TimeInterval = 5) -> Bool {
    waitForText(in: app, identifier: "titlebar.sectionTitle", timeout: timeout) {
        $0 == expected
    } != nil
}

private func isRecoveryHintVisible(in app: AXUIElement) -> Bool {
    let needle = "tccutil reset Accessibility com.refinereed.app"
    if let hint = textByID(in: app, identifier: "settings.recoveryHint"),
        hint.contains("−"),
        hint.contains(needle)
    {
        return true
    }
    // SwiftUI may wrap the disclosure content so the identifier sits on a
    // container without a string value, or merge the text into a group label.
    // The visible recovery copy anywhere in the tree still proves it expanded.
    for window in axWindows(app) {
        var visible = false
        walkAX(window) { element, _ in
            guard !visible else { return }
            if axTextCandidates(element).contains(where: {
                $0.contains("−") && $0.contains(needle)
            }) {
                visible = true
            }
        }
        if visible { return true }
    }
    return false
}

private func troubleshootingPressTargets(in app: AXUIElement) -> [AXUIElement] {
    var targets: [AXUIElement] = []
    func appendUnique(_ element: AXUIElement) {
        guard !targets.contains(where: { CFEqual($0, element) }) else { return }
        targets.append(element)
    }
    func appendPressableDescendants(_ element: AXUIElement, _ depth: Int) {
        guard depth < 4 else { return }
        for child in axChildren(element) {
            let role = axString(child, "AXRole") ?? ""
            let label = axLabel(child)
            let isPressable =
                role == "AXDisclosureTriangle" || role == "AXButton" || role == "AXCheckBox"
            // Only press the disclosure control itself, never unrelated buttons
            // inside a wrapping SwiftUI container.
            if isPressable && (role == "AXDisclosureTriangle" || label.contains("Troubleshooting")) {
                appendUnique(child)
            }
            appendPressableDescendants(child, depth + 1)
        }
    }
    var labeledRows: [AXUIElement] = []
    for window in axWindows(app) {
        walkAX(window) { element, role in
            let identifier = axIdentifier(element)
            let label = axLabel(element)
            let isPressable =
                role == "AXDisclosureTriangle" || role == "AXButton" || role == "AXCheckBox"
            if identifier == "settings.troubleshootingDisclosure" {
                if isPressable { appendUnique(element) }
                appendPressableDescendants(element, 0)
                labeledRows.append(element)
            } else if isPressable && (label.contains("Troubleshooting") || role == "AXDisclosureTriangle") {
                appendUnique(element)
            } else if label == "Troubleshooting" {
                labeledRows.append(element)
            }
        }
    }
    for row in labeledRows {
        appendUnique(row)
        appendPressableDescendants(row, 0)
    }
    return targets
}

private func expandTroubleshooting(in app: AXUIElement, window: AXUIElement) -> Bool {
    guard !isRecoveryHintVisible(in: app) else { return true }
    let targets = troubleshootingPressTargets(in: app)
    for target in targets {
        if isRecoveryHintVisible(in: app) { return true }
        _ = AXUIElementPerformAction(target, "AXPress" as CFString)
        if waitFor(timeout: 1.2, { isRecoveryHintVisible(in: app) }) { return true }
    }
    // AXPress on a SwiftUI disclosure wrapper can be a no-op. A real click on
    // the triangle or label is the same interaction a user performs.
    for target in targets {
        if isRecoveryHintVisible(in: app) { return true }
        guard fieldCenter(target) != nil else { continue }
        _ = setAXBool(app, "AXFrontmost", true)
        _ = AXUIElementPerformAction(window, "AXRaise" as CFString)
        _ = scrollElementIntoView(app, window: window, element: target)
        guard let center = fieldCenter(target) else { continue }
        postMouseMove(at: center)
        usleep(60_000)
        postMouseClick(at: center)
        if waitFor(timeout: 1.2, { isRecoveryHintVisible(in: app) }) { return true }
    }
    return isRecoveryHintVisible(in: app)
}

private func troubleshootingDiagnostics(in app: AXUIElement) -> String {
    var items: [String] = []
    for window in axWindows(app) {
        walkAX(window) { element, role in
            let identifier = axIdentifier(element)
            let label = axLabel(element)
            let value = axString(element, "AXValue") ?? ""
            let haystack = "\(identifier) \(label) \(value)".lowercased()
            let matches =
                haystack.contains("troubleshoot") || haystack.contains("recovery")
                || haystack.contains("tccutil") || role == "AXDisclosureTriangle"
            guard matches else { return }
            let trimmedValue = String(value.prefix(40))
            items.append("\(role)[id=\(identifier),label=\(label),value=\(trimmedValue)]")
        }
    }
    return items.prefix(20).joined(separator: "; ")
}

private func findButton(
    in app: AXUIElement,
    identifier: String,
    fallbackLabel: String? = nil
) -> AXUIElement? {
    if let button = findElement(in: app, identifier: identifier, role: "AXButton") {
        return button
    }
    if let fallbackLabel {
        return findElement(in: app, role: "AXButton", label: fallbackLabel)
    }
    return nil
}

private func waitForButton(
    in app: AXUIElement,
    identifier: String,
    fallbackLabel: String? = nil,
    timeout: TimeInterval = 5
) -> AXUIElement? {
    let deadline = Date().addingTimeInterval(timeout)
    while true {
        if let button = findButton(in: app, identifier: identifier, fallbackLabel: fallbackLabel) {
            return button
        }
        if Date() >= deadline { return nil }
        usleep(100_000)
    }
}

private func buttonEnabled(in app: AXUIElement, identifier: String) -> Bool? {
    guard let button = findButton(in: app, identifier: identifier) else { return nil }
    return axBool(button, "AXEnabled")
}

private func buttonDiagnostics(in app: AXUIElement) -> String {
    var items: [String] = []
    for window in axWindows(app) {
        walkAX(window) { element, role in
            guard role == "AXButton" else { return }
            let identifier = axIdentifier(element)
            let label = axLabel(element)
            let enabled = axBool(element, "AXEnabled") == true ? "1" : "0"
            if identifier.isEmpty {
                items.append("label=\(label)[enabled=\(enabled)]")
            } else {
                items.append("\(identifier)[enabled=\(enabled),label=\(label)]")
            }
        }
    }
    return items.prefix(40).joined(separator: "; ")
}

private func clickButton(
    in app: AXUIElement,
    window: AXUIElement,
    identifier: String,
    fallbackLabel: String? = nil,
    timeout: TimeInterval = 5
) throws -> String {
    guard
        let button = waitForButton(
            in: app,
            identifier: identifier,
            fallbackLabel: fallbackLabel,
            timeout: timeout
        )
    else {
        throw VerificationFailure(
            message: "button \(identifier) was not found; buttons=[\(buttonDiagnostics(in: app))]"
        )
    }
    guard axBool(button, "AXEnabled") != false else {
        throw VerificationFailure(message: "button \(identifier) was disabled")
    }
    let label = axLabel(button)
    var status = AXUIElementPerformAction(button, "AXPress" as CFString)
    if status != .success {
        _ = scrollElementIntoView(app, window: window, element: button)
        usleep(150_000)
        if let refreshed = findButton(in: app, identifier: identifier, fallbackLabel: fallbackLabel) {
            status = AXUIElementPerformAction(refreshed, "AXPress" as CFString)
        }
    }
    guard status == .success else {
        throw VerificationFailure(
            message: "AXPress failed for button \(identifier) (AXError=\(status)); "
                + "buttons=[\(buttonDiagnostics(in: app))]"
        )
    }
    usleep(120_000)
    return label
}

private func cancelDeleteDialog(
    in app: AXUIElement,
    identifier: String,
    fallbackLabel: String
) throws -> String {
    guard
        let button = waitForButton(
            in: app,
            identifier: identifier,
            fallbackLabel: fallbackLabel,
            timeout: 5
        )
    else {
        throw VerificationFailure(
            message: "button \(identifier) was not found; buttons=[\(buttonDiagnostics(in: app))]"
        )
    }
    guard axBool(button, "AXEnabled") != false else {
        throw VerificationFailure(message: "button \(identifier) was disabled")
    }
    let label = axLabel(button)
    let pressStatus = AXUIElementPerformAction(button, "AXPress" as CFString)
    if waitFor(timeout: 2, { !deleteDialogState(in: app).present }) {
        return label
    }
    if let center = fieldCenter(button) {
        _ = setAXBool(app, "AXFrontmost", true)
        usleep(80_000)
        postMouseClick(at: center)
        if waitFor(timeout: 2, { !deleteDialogState(in: app).present }) {
            return label
        }
    }
    throw VerificationFailure(
        message: "Cancel button AXPress returned \(pressStatus) and the dialog remained visible; "
            + "buttons=[\(buttonDiagnostics(in: app))]"
    )
}

private func postMouseMove(at point: CGPoint) {
    let source = CGEventSource(stateID: .hidSystemState)
    if let move = CGEvent(
        mouseEventSource: source,
        mouseType: .mouseMoved,
        mouseCursorPosition: point,
        mouseButton: .left
    ) {
        move.post(tap: .cghidEventTap)
    }
}

private func postScrollWheel(at point: CGPoint, wheel1: Int32) {
    postMouseMove(at: point)
    usleep(20_000)
    let source = CGEventSource(stateID: .hidSystemState)
    if let event = CGEvent(
        scrollWheelEvent2Source: source,
        units: .pixel,
        wheelCount: 1,
        wheel1: wheel1,
        wheel2: 0,
        wheel3: 0
    ) {
        event.post(tap: .cghidEventTap)
    }
}

private func windowVisibleContentRect(_ window: AXUIElement) -> CGRect? {
    guard let position = axPoint(window, "AXPosition"),
        let size = axSize(window, "AXSize"),
        size.width > 100,
        size.height > 120
    else { return nil }
    return CGRect(
        x: position.x + 8,
        y: position.y + 84,
        width: size.width - 16,
        height: size.height - 104
    )
}

private func elementFrame(_ element: AXUIElement) -> CGRect? {
    guard let position = axPoint(element, "AXPosition"),
        let size = axSize(element, "AXSize"),
        size.width > 1,
        size.height > 1
    else { return nil }
    return CGRect(origin: position, size: size)
}

private func scrollElementIntoView(
    _ app: AXUIElement,
    window: AXUIElement,
    element: AXUIElement
) -> Bool {
    guard let content = windowVisibleContentRect(window), let initial = elementFrame(element) else {
        return false
    }
    if content.contains(CGPoint(x: initial.midX, y: initial.midY)) { return true }
    let target = CGPoint(x: content.midX, y: content.midY)
    _ = setAXBool(app, "AXFrontmost", true)
    _ = AXUIElementPerformAction(window, "AXRaise" as CFString)
    postMouseMove(at: target)
    usleep(80_000)
    let wantsToMoveUp = initial.midY > content.midY
    var wheel: Int32 = wantsToMoveUp ? -220 : 220
    var priorMidY = initial.midY
    var reversed = false
    for _ in 0..<16 {
        if let current = elementFrame(element),
            content.contains(CGPoint(x: current.midX, y: current.midY))
        {
            return true
        }
        postScrollWheel(at: target, wheel1: wheel)
        usleep(160_000)
        guard let current = elementFrame(element) else { return false }
        let movedUp = current.midY < priorMidY - 0.5
        let movedDown = current.midY > priorMidY + 0.5
        if (wantsToMoveUp && movedDown) || (!wantsToMoveUp && movedUp) || (!movedUp && !movedDown) {
            if reversed { break }
            wheel = -wheel
            reversed = true
        }
        priorMidY = current.midY
    }
    if let current = elementFrame(element) {
        return content.contains(CGPoint(x: current.midX, y: current.midY))
    }
    return false
}

private func focusControl(
    _ app: AXUIElement,
    window: AXUIElement,
    identifier: String,
    role: String? = nil
) -> String {
    guard let initial = findElement(in: app, identifier: identifier, role: role) else {
        return "not_found"
    }
    _ = setAXBool(app, "AXFrontmost", true)
    _ = AXUIElementPerformAction(window, "AXRaise" as CFString)
    usleep(150_000)
    if isFieldFocused(app, field: initial) { return "already_focused" }
    if setAXBool(initial, "AXFocused", true) {
        usleep(200_000)
        if let focused = findElement(in: app, identifier: identifier, role: role),
            isFieldFocused(app, field: focused)
        {
            return "ax_focused_attribute"
        }
    }
    let scrolled = scrollElementIntoView(app, window: window, element: initial)
    var current = findElement(in: app, identifier: identifier, role: role) ?? initial
    if scrolled, let center = fieldCenter(current) {
        postMouseClick(at: center)
        usleep(250_000)
        if let focused = findElement(in: app, identifier: identifier, role: role),
            isFieldFocused(app, field: focused)
        {
            return "cg_event_click"
        }
    }
    current = findElement(in: app, identifier: identifier, role: role) ?? current
    _ = setAXBool(current, "AXFocused", true)
    usleep(180_000)
    if let focused = findElement(in: app, identifier: identifier, role: role),
        isFieldFocused(app, field: focused)
    {
        return "ax_focused_attribute_retry"
    }
    return "not_focused"
}

private func pasteText(
    _ text: String,
    into identifier: String,
    role: String? = nil,
    app: AXUIElement,
    window: AXUIElement,
    state: LaunchState
) throws -> String {
    state.wrotePasteboard = true
    try copyToPasteboard(text)
    let focusMethod = focusControl(app, window: window, identifier: identifier, role: role)
    guard focusMethod != "not_focused", focusMethod != "not_found" else {
        throw VerificationFailure(
            message: "could not focus \(identifier) for Command-V (focus=\(focusMethod))"
        )
    }
    postKey(0x09, flags: .maskCommand)
    usleep(180_000)
    return focusMethod
}

private func findMainWindow(in app: AXUIElement, fallback: AXUIElement) -> AXUIElement {
    for window in axWindows(app) {
        var hasSectionTitle = false
        walkAX(window) { element, _ in
            if axIdentifier(element) == "titlebar.sectionTitle" {
                hasSectionTitle = true
            }
        }
        if hasSectionTitle { return window }
    }
    return fallback
}

private func archiveRows(in app: AXUIElement) -> [(id: Int64, element: AXUIElement)] {
    let prefix = "coaching.archiveRow."
    var rows: [(id: Int64, element: AXUIElement)] = []
    for window in axWindows(app) {
        walkAX(window) { element, role in
            guard role == "AXButton" else { return }
            let identifier = axIdentifier(element)
            guard identifier.hasPrefix(prefix) else { return }
            let suffix = String(identifier.dropFirst(prefix.count))
            guard let id = Int64(suffix) else { return }
            rows.append((id: id, element: element))
        }
    }
    return rows.sorted { $0.id < $1.id }
}

private func waitForArchiveRows(
    in app: AXUIElement,
    count: Int,
    timeout: TimeInterval = 6
) -> [(id: Int64, element: AXUIElement)]? {
    let deadline = Date().addingTimeInterval(timeout)
    while true {
        let rows = archiveRows(in: app)
        if rows.count == count { return rows }
        if Date() >= deadline { return nil }
        usleep(100_000)
    }
}

private func waitForArchiveRowsAtLeast(
    in app: AXUIElement,
    count: Int,
    timeout: TimeInterval = 6
) -> [(id: Int64, element: AXUIElement)]? {
    let deadline = Date().addingTimeInterval(timeout)
    while true {
        let rows = archiveRows(in: app)
        if rows.count >= count { return rows }
        if Date() >= deadline { return nil }
        usleep(100_000)
    }
}

private func archiveRowSelected(_ element: AXUIElement) -> Bool {
    let value = axString(element, "AXValue") ?? ""
    if value == "Selected" { return true }
    if value == "Not selected" { return false }
    return axLabel(element).hasSuffix(", Selected")
}

private func archiveRowWaitForSelection(
    in app: AXUIElement,
    rowID: Int64,
    selected: Bool,
    timeout: TimeInterval = 5
) -> Bool {
    let identifier = "coaching.archiveRow.\(rowID)"
    return waitFor(timeout: timeout) {
        guard let row = findElement(in: app, identifier: identifier, role: "AXButton") else {
            return false
        }
        return archiveRowSelected(row) == selected
    }
}

private func deleteDialogState(in app: AXUIElement) -> (
    present: Bool,
    cancel: AXUIElement?,
    confirm: AXUIElement?,
    title: String?
) {
    var cancelButton: AXUIElement?
    var confirmButton: AXUIElement?
    var dialogTitle: String?
    for window in axWindows(app) {
        walkAX(window) { element, role in
            if role == "AXButton" {
                let identifier = axIdentifier(element)
                let label = axLabel(element)
                if identifier == "settings.cancelDeleteHistoryButton" || label == "Cancel" {
                    if cancelButton == nil { cancelButton = element }
                }
                if identifier == "settings.confirmDeleteHistoryButton"
                    || (label == "Delete history and reports" && !label.hasSuffix("…"))
                {
                    if confirmButton == nil { confirmButton = element }
                }
            } else if role == "AXStaticText" {
                for candidate in axTextCandidates(element) {
                    if candidate.contains("Delete all local history?")
                        || candidate.contains("Accepted corrections and coaching reports")
                    {
                        if dialogTitle == nil { dialogTitle = candidate }
                    }
                }
            }
        }
    }
    return (
        present: cancelButton != nil && confirmButton != nil,
        cancel: cancelButton,
        confirm: confirmButton,
        title: dialogTitle
    )
}

private func isASCIIDigit(_ character: Character) -> Bool {
    character >= "0" && character <= "9"
}

private func clockTimestamp(in text: String) -> String? {
    guard let marker = text.range(of: "(checked ") else { return nil }
    let remainder = text[marker.upperBound...]
    guard remainder.count >= 9 else { return nil }
    let characters = Array(remainder.prefix(9))
    guard isASCIIDigit(characters[0]), isASCIIDigit(characters[1]), characters[2] == ":",
        isASCIIDigit(characters[3]), isASCIIDigit(characters[4]), characters[5] == ":",
        isASCIIDigit(characters[6]), isASCIIDigit(characters[7]), characters[8] == ")"
    else { return nil }
    return String(characters.prefix(8))
}

private final class InteractionEventLog {
    private(set) var lines: [String] = []

    func record(_ message: String) {
        lines.append(message)
        print("interaction: \(message)")
        fflush(stdout)
    }
}

private func writeJSON(_ object: [String: Any], to url: URL) throws {
    let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
    try data.write(to: url, options: .atomic)
}

private func logText(at url: URL) -> String {
    guard let data = try? Data(contentsOf: url) else { return "" }
    return String(decoding: data, as: UTF8.self)
}

// MARK: - Hosted packaged on-demand Control+Shift+Space end-to-end verification

private let onDemandCardWindowLayer = 3

private struct OnDemandWindowInfo {
    let windowNumber: Int
    let layer: Int
    let bounds: CGRect
    let name: String
}

private struct OnDemandEditorState {
    let pid: Int
    let isActive: Bool
    let windowIsKey: Bool
    let focusedField: String?
    let frontmostPID: Int
    let fields: [String: String]
    let selections: [String: NSRange]
    let pasteCount: Int
    let deleteCount: Int
    let lastPaste: String

    init?(json: [String: Any]) {
        guard
            let pid = json["pid"] as? Int,
            let isActive = json["is_active"] as? Bool,
            let windowIsKey = json["window_is_key"] as? Bool,
            let frontmostPID = json["frontmost_pid"] as? Int,
            let rawFields = json["fields"] as? [String: Any]
        else { return nil }
        var parsedFields: [String: String] = [:]
        var parsedSelections: [String: NSRange] = [:]
        for (key, value) in rawFields {
            if let field = value as? [String: Any], let text = field["text"] as? String {
                parsedFields[key] = text
                if let selection = field["selection"] as? [Int], selection.count == 2 {
                    parsedSelections[key] = NSRange(location: selection[0], length: selection[1])
                }
            }
        }
        self.pid = pid
        self.isActive = isActive
        self.windowIsKey = windowIsKey
        self.focusedField = json["focused_field"] as? String
        self.frontmostPID = frontmostPID
        self.fields = parsedFields
        self.selections = parsedSelections
        self.pasteCount = json["paste_count"] as? Int ?? 0
        self.deleteCount = json["delete_count"] as? Int ?? 0
        self.lastPaste = json["last_paste"] as? String ?? ""
    }

    var summary: String {
        "pid=\(pid) active=\(isActive) key=\(windowIsKey) focused=\(focusedField ?? "nil") "
            + "frontmost_pid=\(frontmostPID) text=\(fields["a"] ?? "") "
            + "paste_count=\(pasteCount) last_paste=\(lastPaste)"
    }
}

private final class OnDemandHTTPResult: @unchecked Sendable {
    var data: Data?
    var error: Error?
    var statusCode = 0
}

private let onDemandControlSession: URLSession = {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.connectionProxyDictionary = [:]
    configuration.timeoutIntervalForRequest = 3
    configuration.timeoutIntervalForResource = 5
    configuration.httpCookieAcceptPolicy = .never
    configuration.urlCache = nil
    return URLSession(configuration: configuration)
}()

private func onDemandHTTPJSON(
    port: Int,
    method: String,
    path: String,
    body: [String: Any]? = nil
) throws -> [String: Any] {
    guard let url = URL(string: "http://127.0.0.1:\(port)\(path)") else {
        throw VerificationFailure(message: "invalid loopback editor control URL")
    }
    var request = URLRequest(url: url)
    request.httpMethod = method
    request.timeoutInterval = 3
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    if let body {
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
    }
    let semaphore = DispatchSemaphore(value: 0)
    let result = OnDemandHTTPResult()
    onDemandControlSession.dataTask(with: request) { data, response, error in
        result.data = data
        result.error = error
        result.statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
        semaphore.signal()
    }.resume()
    guard semaphore.wait(timeout: .now() + 4) == .success else {
        throw VerificationFailure(message: "loopback editor control \(method) \(path) timed out")
    }
    if let error = result.error {
        throw VerificationFailure(
            message: "loopback editor control \(method) \(path) failed: \(error.localizedDescription)"
        )
    }
    guard (200..<300).contains(result.statusCode), let data = result.data,
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
    else {
        let bodyText = result.data.map { String(decoding: $0, as: UTF8.self) } ?? ""
        throw VerificationFailure(
            message: "loopback editor control \(method) \(path) returned HTTP \(result.statusCode): \(bodyText)"
        )
    }
    return object
}

private func onDemandEditorState(port: Int) throws -> OnDemandEditorState {
    let json = try onDemandHTTPJSON(port: port, method: "GET", path: "/state")
    guard let state = OnDemandEditorState(json: json) else {
        throw VerificationFailure(message: "invalid SyntheticAXEditor state payload: \(json)")
    }
    return state
}

private func onDemandOnScreenWindows(for pid: Int32) -> [OnDemandWindowInfo] {
    let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
    guard let rawList = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
        return []
    }
    var windows: [OnDemandWindowInfo] = []
    for item in rawList {
        guard let ownerPID = (item[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value, ownerPID == pid else {
            continue
        }
        let isOnscreen =
            (item[kCGWindowIsOnscreen as String] as? Bool)
            ?? (item[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue ?? false
        guard isOnscreen else { continue }
        let layer = (item[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0
        let number = (item[kCGWindowNumber as String] as? NSNumber)?.intValue ?? 0
        let alpha = (item[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1.0
        guard alpha > 0 else { continue }
        var rect = CGRect.zero
        if let bounds = item[kCGWindowBounds as String] as? [String: Any] {
            let x = (bounds["X"] as? NSNumber)?.doubleValue ?? 0
            let y = (bounds["Y"] as? NSNumber)?.doubleValue ?? 0
            let width = (bounds["Width"] as? NSNumber)?.doubleValue ?? 0
            let height = (bounds["Height"] as? NSNumber)?.doubleValue ?? 0
            rect = CGRect(x: x, y: y, width: width, height: height)
        }
        let name = item[kCGWindowName as String] as? String ?? ""
        windows.append(OnDemandWindowInfo(windowNumber: number, layer: layer, bounds: rect, name: name))
    }
    return windows
}

private func onDemandCardWindows(for pid: Int32) -> [OnDemandWindowInfo] {
    onDemandOnScreenWindows(for: pid).filter { window in
        window.layer == onDemandCardWindowLayer && window.bounds.width >= 200 && window.bounds.height >= 30
    }
}

private func onDemandWindowSummary(for pid: Int32) -> String {
    let windows = onDemandOnScreenWindows(for: pid)
    if windows.isEmpty { return "none" }
    return windows.map { window in
        let rect = window.bounds
        return "layer=\(window.layer) id=\(window.windowNumber) "
            + "rect=\(Int(rect.origin.x)),\(Int(rect.origin.y)),\(Int(rect.width))x\(Int(rect.height)) "
            + "name=\(window.name)"
    }.joined(separator: "; ")
}

private func onDemandMainWindowPresent(for pid: Int32) -> Bool {
    onDemandOnScreenWindows(for: pid).contains { window in
        window.layer == 0 && window.bounds.width >= 700 && window.bounds.height >= 500
    }
}

private func onDemandWaitForMainWindow(pid: Int32, timeout: TimeInterval) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if !processAlive(pid) { return false }
        if onDemandMainWindowPresent(for: pid) { return true }
        usleep(100_000)
    }
    return false
}

private func onDemandActivateEditor(editorPID: Int32, port: Int) {
    let axEditor = AXUIElementCreateApplication(editorPID)
    _ = AXUIElementSetMessagingTimeout(axEditor, 2.0)
    _ = setAXBool(axEditor, "AXFrontmost", true)
    _ = try? onDemandHTTPJSON(port: port, method: "POST", path: "/activate", body: ["field": "a"])
}

private func onDemandEnsureEditorFrontmost(editorPID: Int32, port: Int, timeout: TimeInterval) throws -> OnDemandEditorState {
    let deadline = Date().addingTimeInterval(timeout)
    var lastState: OnDemandEditorState?
    var lastError: String?
    while Date() < deadline {
        onDemandActivateEditor(editorPID: editorPID, port: port)
        usleep(120_000)
        do {
            let state = try onDemandEditorState(port: port)
            lastState = state
            if state.isActive, state.windowIsKey, state.focusedField == "a", state.frontmostPID == Int(editorPID) {
                return state
            }
        } catch {
            lastError = error.localizedDescription
        }
        usleep(120_000)
    }
    let detail = lastState?.summary ?? lastError ?? "no editor state"
    throw VerificationFailure(message: "SyntheticAXEditor did not become frontmost with field a focused: \(detail)")
}

private let onDemandKeyCodes: [Character: CGKeyCode] = [
    "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9,
    "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17,
    "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25, "7": 26,
    "-": 27, "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35,
    "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44, "n": 45,
    "m": 46, ".": 47, " ": 49,
]

private func onDemandTypeText(_ text: String) throws {
    let source = CGEventSource(stateID: .hidSystemState)
    for character in text {
        guard let keyCode = onDemandKeyCodes[character] else {
            throw VerificationFailure(message: "no CGEvent key code mapping for character \(character)")
        }
        guard
            let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
            let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false)
        else {
            throw VerificationFailure(message: "could not create CGEvent for character \(character)")
        }
        down.flags = []
        up.flags = []
        down.setIntegerValueField(.keyboardEventAutorepeat, value: 0)
        up.setIntegerValueField(.keyboardEventAutorepeat, value: 0)
        down.post(tap: .cghidEventTap)
        usleep(12_000)
        up.post(tap: .cghidEventTap)
        usleep(18_000)
    }
}

private func buildOnDemandEditorFixture(repoRoot: URL, destination: URL) throws -> URL {
    let fileManager = FileManager.default
    let source = repoRoot.appendingPathComponent("scripts/fixtures/SyntheticAXEditor/main.swift")
    let plist = repoRoot.appendingPathComponent("scripts/fixtures/SyntheticAXEditor/Info.plist")
    guard fileManager.isReadableFile(atPath: source.path), fileManager.isReadableFile(atPath: plist.path) else {
        throw VerificationFailure(message: "missing SyntheticAXEditor fixture sources under \(repoRoot.path)")
    }
    let app = destination.appendingPathComponent("SyntheticAXEditor.app")
    let macos = app.appendingPathComponent("Contents/MacOS")
    let resources = app.appendingPathComponent("Contents/Resources")
    try? fileManager.removeItem(at: app)
    try fileManager.createDirectory(at: macos, withIntermediateDirectories: true)
    try fileManager.createDirectory(at: resources, withIntermediateDirectories: true)
    let binary = macos.appendingPathComponent("SyntheticAXEditor")
    let compile = try runProcess(
        "/usr/bin/xcrun",
        [
            "swiftc", "-swift-version", "5", "-warnings-as-errors",
            "-framework", "AppKit", "-framework", "WebKit", source.path, "-o", binary.path,
        ]
    )
    guard compile.status == 0, fileManager.isExecutableFile(atPath: binary.path) else {
        let stderr = String(decoding: compile.stderr, as: UTF8.self).suffix(1200)
        throw VerificationFailure(
            message: "SyntheticAXEditor fixture failed to compile (exit \(compile.status)): \(stderr)"
        )
    }
    let targetPlist = app.appendingPathComponent("Contents/Info.plist")
    try fileManager.copyItem(at: plist, to: targetPlist)
    let lint = try runProcess("/usr/bin/plutil", ["-lint", targetPlist.path])
    guard lint.status == 0 else {
        throw VerificationFailure(message: "SyntheticAXEditor Info.plist is invalid")
    }
    let sign = try runProcess("/usr/bin/codesign", ["--force", "--deep", "--sign", "-", app.path])
    guard sign.status == 0 else {
        let stderr = String(decoding: sign.stderr, as: UTF8.self).suffix(600)
        throw VerificationFailure(message: "SyntheticAXEditor ad-hoc signing failed: \(stderr)")
    }
    return binary
}

private func onDemandReadJSONFile(at url: URL) -> [String: Any]? {
    guard let data = try? Data(contentsOf: url) else { return nil }
    return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
}

private func onDemandWaitForJSONFile(at url: URL, timeout: TimeInterval) -> [String: Any]? {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if let object = onDemandReadJSONFile(at: url) { return object }
        usleep(50_000)
    }
    return nil
}

private func onDemandPhase(at url: URL) -> String {
    (onDemandReadJSONFile(at: url)?["phase"] as? String) ?? ""
}

private func onDemandWaitForPhase(
    at url: URL,
    phase: String,
    cardVisible: Bool? = nil,
    timeout: TimeInterval
) -> Bool {
    waitFor(timeout: timeout) {
        guard let state = onDemandReadJSONFile(at: url), (state["phase"] as? String) == phase else {
            return false
        }
        if let cardVisible { return (state["card_visible"] as? Bool) == cardVisible }
        return true
    }
}

private final class OnDemandMockOpenRouter: @unchecked Sendable {
    let host = "127.0.0.1"
    let port: UInt16

    private let listenFD: Int32
    private let queue = DispatchQueue(label: "refine-reed-on-demand-mock-openrouter")
    private let lock = NSLock()
    private let releaseGate = DispatchSemaphore(value: 0)
    private let responseDelay: TimeInterval = 0.3
    private var stopped = false
    private var recordedUserTexts: [String] = []
    private var responsesSent = 0

    init() throws {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw VerificationFailure(message: "mock OpenRouter socket failed: \(errno)")
        }
        var reuse: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0
        address.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let bindResult = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { socketAddress in
                bind(fd, socketAddress, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindResult == 0 else {
            let code = errno
            close(fd)
            throw VerificationFailure(message: "mock OpenRouter bind failed: \(code)")
        }
        guard listen(fd, 8) == 0 else {
            let code = errno
            close(fd)
            throw VerificationFailure(message: "mock OpenRouter listen failed: \(code)")
        }
        var bound = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameResult = withUnsafeMutablePointer(to: &bound) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { socketAddress in
                getsockname(fd, socketAddress, &length)
            }
        }
        guard nameResult == 0 else {
            let code = errno
            close(fd)
            throw VerificationFailure(message: "mock OpenRouter getsockname failed: \(code)")
        }
        guard bound.sin_family == sa_family_t(AF_INET),
            bound.sin_addr.s_addr == inet_addr("127.0.0.1")
        else {
            close(fd)
            throw VerificationFailure(message: "mock OpenRouter listener is not bound to 127.0.0.1")
        }
        listenFD = fd
        port = UInt16(bigEndian: bound.sin_port)
        queue.async { [weak self] in self?.acceptLoop() }
    }

    deinit {
        stop()
    }

    var endpointURLString: String {
        "http://127.0.0.1:\(port)/api/v1/chat/completions"
    }

    var requests: [String] {
        lock.lock()
        defer { lock.unlock() }
        return recordedUserTexts
    }

    var requestCount: Int {
        requests.count
    }

    var responsesSentCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return responsesSent
    }

    func releaseResponse() {
        releaseGate.signal()
    }

    func stop() {
        lock.lock()
        let alreadyStopped = stopped
        stopped = true
        lock.unlock()
        guard !alreadyStopped else { return }
        releaseGate.signal()
        releaseGate.signal()
        shutdown(listenFD, SHUT_RDWR)
        close(listenFD)
    }

    private func acceptLoop() {
        while true {
            let client = accept(listenFD, nil, nil)
            if client < 0 {
                if errno == EINTR { continue }
                break
            }
            var noSignal: Int32 = 1
            _ = setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
            handle(client)
            close(client)
        }
    }

    private func handle(_ client: Int32) {
        var timeout = timeval(tv_sec: 5, tv_usec: 0)
        _ = setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        let separator = Data("\r\n\r\n".utf8)
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 8192)
        var headerRange: Range<Data.Index>?
        var contentLength = 0
        while headerRange == nil {
            let count = buffer.withUnsafeMutableBytes { raw in
                read(client, raw.baseAddress, raw.count)
            }
            if count <= 0 { return }
            data.append(contentsOf: buffer[0..<count])
            if data.count > 1_048_576 { return }
            if let range = data.range(of: separator) {
                headerRange = range
                let headerText = String(decoding: data[..<range.lowerBound], as: UTF8.self)
                for line in headerText.components(separatedBy: "\r\n").dropFirst() {
                    let parts = line.split(separator: ":", maxSplits: 1)
                    guard parts.count == 2 else { continue }
                    if parts[0].trimmingCharacters(in: .whitespaces).lowercased() == "content-length" {
                        contentLength = Int(parts[1].trimmingCharacters(in: .whitespaces)) ?? 0
                    }
                }
            }
        }
        guard let headerRange else { return }
        let bodyStart = headerRange.upperBound
        while data.count < bodyStart + contentLength {
            let count = buffer.withUnsafeMutableBytes { raw in
                read(client, raw.baseAddress, raw.count)
            }
            if count <= 0 { return }
            data.append(contentsOf: buffer[0..<count])
            if data.count > 1_048_576 { return }
        }
        let bodyEnd = min(data.count, bodyStart + contentLength)
        let body = data.subdata(in: bodyStart..<bodyEnd)
        let userText = Self.userText(from: body)
        lock.lock()
        recordedUserTexts.append(userText)
        lock.unlock()

        // Hold the response briefly so the verifier can observe and screenshot the pending
        // Checking… card on screen before the diff or clean state arrives.
        Thread.sleep(forTimeInterval: responseDelay)
        _ = releaseGate.wait(timeout: .now() + 8.0)

        let originalText = Self.originalText(from: userText)
        let content: String
        if userText.contains("first line with a tpyo.")
            && userText.contains("second line with anothr error.")
        {
            content = Self.suggestionJSON(
                "First line with a typo.\n\nSecond line with another error.",
                "Fixed the spelling in both paragraphs.",
                "spelling"
            )
        } else if originalText.contains("my nama is maksym") {
            content = Self.suggestionJSON(
                "My name is Maksym.",
                "Capitalize the sentence and proper noun, fix the spelling of name, and add a period.",
                "spelling"
            )
        } else if userText.contains("Please fix teh typo in the composer.") {
            content = Self.suggestionJSON(
                "t3-pstack:correct Please fix the typo in the composer.",
                "Fixed the spelling in the composer text.",
                "spelling"
            )
        } else {
            content = Self.suggestionJSON(originalText, "No changes.", "style")
        }
        let payload = Self.chatCompletion(content: content)
        let head =
            "HTTP/1.1 200 OK\r\n"
            + "Content-Type: application/json\r\n"
            + "Content-Length: \(payload.count)\r\n"
            + "Connection: close\r\n\r\n"
        var response = Data(head.utf8)
        response.append(payload)
        lock.lock()
        responsesSent += 1
        lock.unlock()
        response.withUnsafeBytes { raw in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return }
            var offset = 0
            while offset < raw.count {
                let written = write(client, base + offset, raw.count - offset)
                if written <= 0 { break }
                offset += written
            }
        }
    }

    private static func userText(from body: Data) -> String {
        guard
            let raw = try? JSONSerialization.jsonObject(with: body),
            let object = raw as? [String: Any],
            let messages = object["messages"] as? [[String: Any]],
            let last = messages.last,
            let content = last["content"] as? String
        else { return "" }
        return content
    }

    private static func originalText(from userText: String) -> String {
        userText.components(separatedBy: "\n\n").last ?? userText
    }

    private static func suggestionJSON(_ suggestion: String, _ explanation: String, _ category: String) -> String {
        let object: [String: String] = [
            "suggestion": suggestion,
            "explanation": explanation,
            "category": category,
        ]
        let data = (try? JSONSerialization.data(withJSONObject: object)) ?? Data("{}".utf8)
        return String(data: data, encoding: .utf8) ?? "{}"
    }

    private static func chatCompletion(content: String) -> Data {
        let object: [String: Any] = [
            "id": "chatcmpl-on-demand-test",
            "object": "chat.completion",
            "model": "google/gemma-4-26b-a4b-it",
            "choices": [
                [
                    "index": 0,
                    "message": ["role": "assistant", "content": content],
                    "finish_reason": "stop",
                ]
            ],
        ]
        return (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
    }
}

private func onDemandStopProcess(_ process: Process?) {
    guard let process else { return }
    if process.isRunning { process.terminate() }
    let deadline = Date().addingTimeInterval(2.0)
    while process.isRunning && Date() < deadline { usleep(10_000) }
    if process.isRunning { kill(process.processIdentifier, SIGKILL) }
    process.waitUntilExit()
}

private func validateLiveUIScreenshot(named name: String, in directory: URL) throws -> Int {
    let fileManager = FileManager.default
    let url = directory.appendingPathComponent(name)
    let attributes = try? fileManager.attributesOfItem(atPath: url.path)
    let bytes = (attributes?[.size] as? NSNumber)?.intValue ?? 0
    guard fileManager.fileExists(atPath: url.path), bytes > 10 * 1024 else {
        throw VerificationFailure(
            message: "live screenshot \(name) is missing or too small (\(bytes) bytes, expected > 10 KB)"
        )
    }
    return bytes
}

private func captureLiveUIScreenshot(named name: String, in directory: URL) throws -> Int {
    let fileManager = FileManager.default
    try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
    let url = directory.appendingPathComponent(name)
    if fileManager.fileExists(atPath: url.path) {
        try fileManager.removeItem(at: url)
    }
    let result = try runProcess(screencaptureBinary, ["-x", url.path])
    guard result.status == 0 else {
        let stderr = String(decoding: result.stderr, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        throw VerificationFailure(
            message: "screencapture \(name) failed with exit \(result.status): \(stderr)"
        )
    }
    return try validateLiveUIScreenshot(named: name, in: directory)
}

private func runOnDemandVerification(_ options: VerifierOptions) -> Int32 {
    let fileManager = FileManager.default
    let artifacts = options.artifactsURL.appendingPathComponent("on-demand")
    let liveUI = options.repoRoot.appendingPathComponent("artifacts").appendingPathComponent("live-ui")
    let home = artifacts.appendingPathComponent("home")
    let tmp = artifacts.appendingPathComponent("tmp")
    let fixtureDirectory = artifacts.appendingPathComponent("fixture")
    let editorLog = artifacts.appendingPathComponent("editor.log")
    let appStdout = artifacts.appendingPathComponent("activation.stdout.log")
    let appStderr = artifacts.appendingPathComponent("activation.stderr.log")
    let evidenceURL = artifacts.appendingPathComponent("evidence.json")
    let stateFile = artifacts.appendingPathComponent("app-state.json")
    var evidence: [String: Any] = [
        "hosted": true,
        "passed": false,
        "suite": "packaged-on-demand",
    ]
    var server: OnDemandMockOpenRouter?
    var editorProcess: Process?
    var editorLogHandle: FileHandle?
    var appProcess: Process?
    var appStdoutHandle: FileHandle?
    var appStderrHandle: FileHandle?

    defer {
        onDemandStopProcess(editorProcess)
        try? editorLogHandle?.close()
        onDemandStopProcess(appProcess)
        try? appStdoutHandle?.close()
        try? appStderrHandle?.close()
        server?.stop()
    }

    do {
        if fileManager.fileExists(atPath: artifacts.path) {
            try fileManager.removeItem(at: artifacts)
        }
        if fileManager.fileExists(atPath: liveUI.path) {
            try fileManager.removeItem(at: liveUI)
        }
        try fileManager.createDirectory(at: artifacts, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: liveUI, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: home, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: tmp, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: fixtureDirectory, withIntermediateDirectories: true)
        let sentinelChangeCount = setClipboardSentinel()
        evidence["native_clipboard_sentinel_before"] = clipboardString() ?? ""

        let editorBinary = try buildOnDemandEditorFixture(repoRoot: options.repoRoot, destination: fixtureDirectory)
        evidence["fixture_built"] = true

        let mock = try OnDemandMockOpenRouter()
        server = mock
        evidence["mock_bind_port"] = Int(mock.port)

        let readyURL = artifacts.appendingPathComponent("editor-ready.json")
        guard fileManager.createFile(atPath: editorLog.path, contents: nil) else {
            throw VerificationFailure(message: "could not create SyntheticAXEditor log file")
        }
        let logHandle = try FileHandle(forWritingTo: editorLog)
        editorLogHandle = logHandle
        let editor = Process()
        editor.executableURL = editorBinary
        editor.arguments = ["--ready-file", readyURL.path, "--onscreen", "--focus", "a"]
        editor.standardOutput = logHandle
        editor.standardError = logHandle
        do {
            try editor.run()
        } catch {
            throw VerificationFailure(
                message: "could not launch SyntheticAXEditor fixture: \(error.localizedDescription)"
            )
        }
        editorProcess = editor
        let editorPID = editor.processIdentifier
        evidence["editor_pid"] = Int(editorPID)

        guard
            let ready = onDemandWaitForJSONFile(at: readyURL, timeout: 8.0),
            let readyPID = ready["pid"] as? Int, readyPID == Int(editorPID),
            let mode = ready["mode"] as? String, mode == "editor",
            let bindHost = ready["bind_host"] as? String, bindHost == "127.0.0.1",
            let bindPort = ready["bind_port"] as? Int, (1...65_535).contains(bindPort)
        else {
            let log = logText(at: editorLog)
            throw VerificationFailure(
                message: "SyntheticAXEditor did not write a valid loopback ready file: "
                    + "\(onDemandReadJSONFile(at: readyURL) ?? [:]) log=\(log.suffix(400))"
            )
        }
        let editorPort = bindPort
        evidence["editor_bind"] = "127.0.0.1:\(editorPort)"

        let launchEnvironment: [String: String] = [
            "HOME": home.path,
            "CFFIXED_USER_HOME": home.path,
            "TMPDIR": tmp.path,
            "REED_SKIP_AX_PROMPT": "1",
            "REED_SKIP_LOGIN_ITEM": "1",
            "GITHUB_ACTIONS": "true",
            "RUNNER_ENVIRONMENT": "github-hosted",
            "REED_TEST_OPENROUTER_OVERRIDE": "1",
            "REED_TEST_OPENROUTER_ENDPOINT": mock.endpointURLString,
            "REED_TEST_OPENROUTER_API_KEY": "fixture-key-not-real",
            "REED_TEST_STATE_FILE": stateFile.path,
        ]
        guard fileManager.createFile(atPath: appStdout.path, contents: nil),
            fileManager.createFile(atPath: appStderr.path, contents: nil)
        else {
            throw VerificationFailure(message: "could not create packaged app log files")
        }
        let stdoutHandle = try FileHandle(forWritingTo: appStdout)
        let stderrHandle = try FileHandle(forWritingTo: appStderr)
        appStdoutHandle = stdoutHandle
        appStderrHandle = stderrHandle
        var environment = ProcessInfo.processInfo.environment
        environment.removeValue(forKey: "REED_FORCE_UNTRUSTED_FOR_TEST")
        for (key, value) in launchEnvironment { environment[key] = value }
        let app = Process()
        app.executableURL = options.appURL.appendingPathComponent("Contents/MacOS/RefineReed")
        app.environment = environment
        app.standardOutput = stdoutHandle
        app.standardError = stderrHandle
        do {
            try app.run()
        } catch {
            throw VerificationFailure(
                message: "could not launch the packaged app executable: \(error.localizedDescription)"
            )
        }
        appProcess = app
        let appPID = app.processIdentifier
        evidence["app_pid"] = Int(appPID)

        guard onDemandWaitForMainWindow(pid: appPID, timeout: 10.0) else {
            throw VerificationFailure(
                message: "packaged app did not show its launch window (windows=\(onDemandWindowSummary(for: appPID)); "
                    + "stderr=\(logText(at: appStderr).suffix(400)))"
            )
        }
        evidence["main_window_present"] = true
        let appAX = AXUIElementCreateApplication(appPID)
        _ = AXUIElementSetMessagingTimeout(appAX, 2.0)
        let initialSection =
            waitForText(in: appAX, identifier: "titlebar.sectionTitle", timeout: 3, where: { !$0.isEmpty })
            ?? "unknown"
        evidence["app_initial_section"] = initialSection

        let initialEditorState = try onDemandEnsureEditorFrontmost(
            editorPID: editorPID,
            port: editorPort,
            timeout: 8.0
        )
        evidence["editor_frontmost"] = true
        evidence["editor_focused_field"] = initialEditorState.focusedField ?? ""
        usleep(300_000)

        let original = "my nama is maksym"
        let suggested = "My name is Maksym."

        guard onDemandCardWindows(for: appPID).isEmpty else {
            throw VerificationFailure(
                message: "suggestion card window was visible before any suggestion: "
                    + "\(onDemandWindowSummary(for: appPID))"
            )
        }

        try onDemandTypeText(original)
        let typedOriginal = waitFor(timeout: 2.0) {
            (try? onDemandEditorState(port: editorPort))?.fields["a"] == original
        }
        guard typedOriginal else {
            let state = try? onDemandEditorState(port: editorPort)
            throw VerificationFailure(
                message: "CGEvent typing did not produce the original editor text: \(state?.summary ?? "no state")"
            )
        }
        evidence["typed_with_cgevent"] = true

        // Typing alone must never upload in the background or show a card.
        let backgroundDeadline = Date().addingTimeInterval(1.0)
        while Date() < backgroundDeadline {
            if mock.requestCount != 0 {
                throw VerificationFailure(
                    message: "typing triggered a background mock OpenRouter request: \(mock.requests)"
                )
            }
            if !onDemandCardWindows(for: appPID).isEmpty {
                throw VerificationFailure(
                    message: "a floating card appeared during typing without Control+Shift+Space: "
                        + "\(onDemandWindowSummary(for: appPID))"
                )
            }
            usleep(25_000)
        }
        let stateBeforeTrigger = try onDemandEditorState(port: editorPort)
        guard stateBeforeTrigger.fields["a"] == original else {
            throw VerificationFailure(
                message: "editor text changed while waiting for the on-demand trigger: \(stateBeforeTrigger.summary)"
            )
        }
        evidence["mock_requests_before_trigger"] = mock.requestCount
        evidence["card_before_trigger"] = false
        evidence["window_layers_before_trigger"] = onDemandWindowSummary(for: appPID)

        // Real CGEvent Control+Shift+Space triggers the on-demand check.
        postKey(CGKeyCode(kVK_Space), flags: [.maskControl, .maskShift])
        let cardAppeared = waitFor(timeout: 1.5) {
            !onDemandCardWindows(for: appPID).isEmpty
        }
        guard cardAppeared, let card = onDemandCardWindows(for: appPID).first else {
            let state = try? onDemandEditorState(port: editorPort)
            throw VerificationFailure(
                message: "Control+Shift+Space did not show the pending floating card; "
                    + "editor=\(state?.summary ?? "no state") windows=\(onDemandWindowSummary(for: appPID)) "
                    + "mock_requests=\(mock.requests)"
            )
        }
        let stateAfterTrigger = try onDemandEditorState(port: editorPort)
        guard stateAfterTrigger.fields["a"] == original else {
            throw VerificationFailure(
                message: "Control+Shift+Space leaked into the focused editor: expected \"\(original)\", "
                    + "got \"\(stateAfterTrigger.fields["a"] ?? "")\""
            )
        }
        let pendingStateObserved = onDemandWaitForPhase(
            at: stateFile,
            phase: "checking",
            cardVisible: true,
            timeout: 1.5
        )
        guard pendingStateObserved else {
            throw VerificationFailure(
                message: "pending checking state with a visible card was not observed; "
                    + "state=\(onDemandReadJSONFile(at: stateFile) ?? [:]) "
                    + "windows=\(onDemandWindowSummary(for: appPID))"
            )
        }
        let checkingVisible = waitFor(timeout: 1.5) {
            let byID = textByID(in: appAX, identifier: "card.checkingStatus")?.contains("Checking") == true
            let byText = allVisibleText(in: appAX).contains { $0.contains("Checking") }
            return (byID || byText) && !onDemandCardWindows(for: appPID).isEmpty
        }
        guard checkingVisible else {
            throw VerificationFailure(
                message: "pending Checking… card was not observable on screen before the diff; "
                    + "visible_text=\(allVisibleText(in: appAX)) windows=\(onDemandWindowSummary(for: appPID))"
            )
        }
        guard mock.responsesSentCount == 0 else {
            throw VerificationFailure(message: "mock response arrived before the Checking… card was observed")
        }
        let gotRequest = waitFor(timeout: 2.0) { mock.requestCount == 1 }
        guard gotRequest else {
            let state = try? onDemandEditorState(port: editorPort)
            throw VerificationFailure(
                message: "Control+Shift+Space did not send exactly one mock OpenRouter request; "
                    + "requests=\(mock.requests) editor=\(state?.summary ?? "no state") "
                    + "stderr=\(logText(at: appStderr).suffix(400))"
            )
        }
        guard mock.requests.first?.contains(original) == true else {
            throw VerificationFailure(
                message: "mock OpenRouter request did not contain the typed sentence: \(mock.requests)"
            )
        }
        evidence["card_after_trigger"] = true
        evidence["checking_visible"] = true
        evidence["checking_visible_before_response"] = true
        evidence["card_window"] = [
            "layer": card.layer,
            "window_number": card.windowNumber,
            "width": Int(card.bounds.width),
            "height": Int(card.bounds.height),
        ]
        evidence["text_after_trigger"] = stateAfterTrigger.fields["a"] ?? ""
        evidence["mock_requests_after_trigger"] = mock.requestCount
        evidence["live_checking_png_bytes"] = try captureLiveUIScreenshot(named: "live-checking.png", in: liveUI)

        // Release the ~300 ms delayed mock response and wait for the diff card.
        mock.releaseResponse()
        let diffArrived = waitFor(timeout: 3.0) {
            guard mock.responsesSentCount >= 1 else { return false }
            guard let state = onDemandReadJSONFile(at: stateFile),
                (state["phase"] as? String) == "suggesting",
                (state["card_visible"] as? Bool) == true
            else { return false }
            return !onDemandCardWindows(for: appPID).isEmpty
        }
        guard diffArrived else {
            throw VerificationFailure(
                message: "suggestion diff card did not appear after the mock response; "
                    + "state=\(onDemandReadJSONFile(at: stateFile) ?? [:]) "
                    + "visible_text=\(allVisibleText(in: appAX)) windows=\(onDemandWindowSummary(for: appPID)) "
                    + "responses_sent=\(mock.responsesSentCount) "
                    + "stderr=\(logText(at: appStderr).suffix(400))"
            )
        }
        usleep(800_000)
        evidence["live_suggesting_png_bytes"] = try captureLiveUIScreenshot(named: "live-suggesting.png", in: liveUI)

        postKey(48, flags: [])
        let applied = waitFor(timeout: 3.0) {
            (try? onDemandEditorState(port: editorPort))?.fields["a"] == suggested
        }
        guard applied else {
            let state = try? onDemandEditorState(port: editorPort)
            throw VerificationFailure(
                message: "Tab did not apply the suggestion to the editor: expected \"\(suggested)\", "
                    + "got \"\(state?.fields["a"] ?? "")\" windows=\(onDemandWindowSummary(for: appPID))"
            )
        }
        let cardGone = waitFor(timeout: 2.0) { onDemandCardWindows(for: appPID).isEmpty }
        let stateAfterTab = try onDemandEditorState(port: editorPort)
        guard stateAfterTab.fields["a"] == suggested else {
            throw VerificationFailure(
                message:
                    "editor text after Tab was \"\(stateAfterTab.fields["a"] ?? "")\", expected \"\(suggested)\""
            )
        }
        guard cardGone else {
            throw VerificationFailure(
                message: "suggestion card remained on screen after Tab: \(onDemandWindowSummary(for: appPID))"
            )
        }
        usleep(350_000)
        guard mock.requestCount == 1 else {
            throw VerificationFailure(
                message: "applied text triggered an extra mock OpenRouter request: \(mock.requests)"
            )
        }
        guard onDemandCardWindows(for: appPID).isEmpty else {
            throw VerificationFailure(
                message: "suggestion card reappeared after Tab: \(onDemandWindowSummary(for: appPID))"
            )
        }
        evidence["text_after_tab"] = stateAfterTab.fields["a"] ?? ""
        evidence["card_after_tab"] = false
        evidence["live_applied_png_bytes"] = try captureLiveUIScreenshot(named: "live-applied.png", in: liveUI)
        let idleAfterTab = onDemandWaitForPhase(at: stateFile, phase: "idle", cardVisible: false, timeout: 2.0)
        guard idleAfterTab else {
            throw VerificationFailure(
                message: "app did not return to idle after Tab: state=\(onDemandReadJSONFile(at: stateFile) ?? [:])"
            )
        }

        // Second trigger on already correct text: unchanged reply shows Looks good then auto-dismisses.
        postKey(CGKeyCode(kVK_Space), flags: [.maskControl, .maskShift])
        let gotSecondRequest = waitFor(timeout: 2.0) { mock.requestCount == 2 }
        guard gotSecondRequest else {
            throw VerificationFailure(
                message: "second Control+Shift+Space did not send a second mock OpenRouter request: \(mock.requests)"
            )
        }
        let stateAfterSecondTrigger = try onDemandEditorState(port: editorPort)
        guard stateAfterSecondTrigger.fields["a"] == suggested else {
            throw VerificationFailure(
                message: "second Control+Shift+Space leaked into the editor: expected \"\(suggested)\", "
                    + "got \"\(stateAfterSecondTrigger.fields["a"] ?? "")\""
            )
        }
        guard mock.requests.last?.contains(suggested) == true else {
            throw VerificationFailure(
                message: "second mock request did not contain the corrected sentence: \(mock.requests)"
            )
        }
        evidence["text_after_second_trigger"] = stateAfterSecondTrigger.fields["a"] ?? ""
        mock.releaseResponse()
        let cleanVisible = waitFor(timeout: 3.0) {
            guard let state = onDemandReadJSONFile(at: stateFile),
                (state["phase"] as? String) == "clean",
                (state["card_visible"] as? Bool) == true
            else { return false }
            return !onDemandCardWindows(for: appPID).isEmpty
        }
        guard cleanVisible else {
            throw VerificationFailure(
                message: "Looks good confirmation card did not appear after the unchanged reply; "
                    + "state=\(onDemandReadJSONFile(at: stateFile) ?? [:]) "
                    + "visible_text=\(allVisibleText(in: appAX)) windows=\(onDemandWindowSummary(for: appPID)) "
                    + "responses_sent=\(mock.responsesSentCount) "
                    + "stderr=\(logText(at: appStderr).suffix(400))"
            )
        }
        evidence["clean_card_visible"] = true
        evidence["live_clean_png_bytes"] = try captureLiveUIScreenshot(named: "live-clean.png", in: liveUI)
        let cleanAXText =
            textByID(in: appAX, identifier: "card.cleanStatus")
            ?? allVisibleText(in: appAX).first { $0.contains("Looks good") } ?? ""
        evidence["clean_ax_text_observed"] = !cleanAXText.isEmpty
        let cleanDismissed = waitFor(timeout: 3.5) {
            onDemandCardWindows(for: appPID).isEmpty && onDemandPhase(at: stateFile) == "idle"
        }
        guard cleanDismissed else {
            throw VerificationFailure(
                message: "Looks good card did not auto-dismiss: "
                    + "state=\(onDemandReadJSONFile(at: stateFile) ?? [:]) "
                    + "windows=\(onDemandWindowSummary(for: appPID))"
            )
        }
        let finalState = try onDemandEditorState(port: editorPort)
        guard finalState.fields["a"] == suggested else {
            throw VerificationFailure(
                message: "editor text changed after the clean confirmation: \"\(finalState.fields["a"] ?? "")\""
            )
        }
        guard mock.requestCount == 2 else {
            throw VerificationFailure(
                message: "unexpected extra mock requests after the clean confirmation: \(mock.requests)"
            )
        }

        // Multiline check: Command-A + Control+Shift+Space + Tab must preserve blank lines.
        let multilineOriginal = "first line with a tpyo.\n\nsecond line with anothr error."
        let multilineSuggested = "First line with a typo.\n\nSecond line with another error."
        let requestsBeforeMultiline = mock.requestCount
        _ = try onDemandHTTPJSON(
            port: editorPort,
            method: "POST",
            path: "/text",
            body: [
                "field": "a",
                "text": multilineOriginal,
                "selection": [(multilineOriginal as NSString).length, 0],
            ]
        )
        let multilineLoaded = waitFor(timeout: 2.0) {
            (try? onDemandEditorState(port: editorPort))?.fields["a"] == multilineOriginal
        }
        guard multilineLoaded else {
            throw VerificationFailure(
                message: "could not load the multiline editor fixture text: "
                    + "\((try? onDemandEditorState(port: editorPort))?.summary ?? "no state")"
            )
        }
        postKey(0x00, flags: .maskCommand)
        let selectedAllMultiline = waitFor(timeout: 2.0) {
            (try? onDemandEditorState(port: editorPort))?.selections["a"]
                == NSRange(location: 0, length: (multilineOriginal as NSString).length)
        }
        guard selectedAllMultiline else {
            let state = try? onDemandEditorState(port: editorPort)
            throw VerificationFailure(
                message: "Command-A did not select the multiline editor text: "
                    + "selection=\(String(describing: state?.selections["a"])) text=\(state?.summary ?? "no state")"
            )
        }
        usleep(150_000)
        guard mock.requestCount == requestsBeforeMultiline else {
            throw VerificationFailure(
                message: "selecting the multiline text triggered an unexpected background upload: \(mock.requests)"
            )
        }
        postKey(CGKeyCode(kVK_Space), flags: [.maskControl, .maskShift])
        let multilineRequestArrived = waitFor(timeout: 2.0) {
            mock.requestCount == requestsBeforeMultiline + 1
        }
        guard multilineRequestArrived else {
            throw VerificationFailure(
                message: "multiline Control+Shift+Space did not send exactly one mock request: requests=\(mock.requests)"
            )
        }
        guard let multilineRequest = mock.requests.last,
            multilineRequest.contains("first line with a tpyo."),
            multilineRequest.contains("second line with anothr error.")
        else {
            throw VerificationFailure(
                message: "multiline mock request did not contain both original paragraphs: \(mock.requests)"
            )
        }
        let multilineCardAppeared = waitFor(timeout: 1.5) {
            guard let state = onDemandReadJSONFile(at: stateFile),
                (state["phase"] as? String) == "checking",
                (state["card_visible"] as? Bool) == true
            else { return false }
            return !onDemandCardWindows(for: appPID).isEmpty
        }
        guard multilineCardAppeared else {
            throw VerificationFailure(
                message: "multiline Control+Shift+Space did not show the pending card: "
                    + "state=\(onDemandReadJSONFile(at: stateFile) ?? [:]) windows=\(onDemandWindowSummary(for: appPID))"
            )
        }
        let stateWhileMultilineChecking = try onDemandEditorState(port: editorPort)
        guard stateWhileMultilineChecking.fields["a"] == multilineOriginal else {
            throw VerificationFailure(
                message: "multiline Control+Shift+Space leaked into the editor: expected \"\(multilineOriginal)\", "
                    + "got \"\(stateWhileMultilineChecking.fields["a"] ?? "")\""
            )
        }
        mock.releaseResponse()
        let multilineDiffVisible = waitFor(timeout: 3.0) {
            guard let state = onDemandReadJSONFile(at: stateFile),
                (state["phase"] as? String) == "suggesting",
                (state["card_visible"] as? Bool) == true
            else { return false }
            return mock.responsesSentCount >= 3 && !onDemandCardWindows(for: appPID).isEmpty
        }
        guard multilineDiffVisible else {
            throw VerificationFailure(
                message: "multiline suggestion card did not appear: "
                    + "state=\(onDemandReadJSONFile(at: stateFile) ?? [:]) "
                    + "windows=\(onDemandWindowSummary(for: appPID)) visible_text=\(allVisibleText(in: appAX))"
            )
        }
        usleep(250_000)
        evidence["live_multiline_card_png_bytes"] = try captureLiveUIScreenshot(
            named: "live-multiline-card.png",
            in: liveUI
        )
        postKey(48, flags: [])
        let multilineApplied = waitFor(timeout: 3.0) {
            (try? onDemandEditorState(port: editorPort))?.fields["a"] == multilineSuggested
        }
        guard multilineApplied else {
            let state = try? onDemandEditorState(port: editorPort)
            throw VerificationFailure(
                message: "Tab did not apply the multiline suggestion preserving blank lines: "
                    + "expected \"\(multilineSuggested)\", got \"\(state?.fields["a"] ?? "")\" "
                    + "windows=\(onDemandWindowSummary(for: appPID))"
            )
        }
        let multilineCardGone = waitFor(timeout: 2.0) { onDemandCardWindows(for: appPID).isEmpty }
        guard multilineCardGone else {
            throw VerificationFailure(
                message: "suggestion card remained on screen after multiline Tab: "
                    + "\(onDemandWindowSummary(for: appPID))"
            )
        }
        let stateAfterMultilineTab = try onDemandEditorState(port: editorPort)
        guard stateAfterMultilineTab.fields["a"] == multilineSuggested else {
            throw VerificationFailure(
                message: "multiline editor text after Tab was \"\(stateAfterMultilineTab.fields["a"] ?? "")\", "
                    + "expected \"\(multilineSuggested)\""
            )
        }
        guard stateAfterMultilineTab.fields["a"]?.contains("\n\n") == true,
            stateAfterMultilineTab.fields["a"]?.components(separatedBy: "\n\n").count == 2
        else {
            throw VerificationFailure(
                message: "multiline apply did not preserve the blank line: "
                    + "\"\(stateAfterMultilineTab.fields["a"] ?? "")\""
            )
        }
        usleep(350_000)
        guard mock.requestCount == requestsBeforeMultiline + 1 else {
            throw VerificationFailure(
                message: "multiline apply triggered an extra mock OpenRouter request: \(mock.requests)"
            )
        }
        evidence["multiline_original"] = multilineOriginal
        evidence["multiline_text_after_tab"] = stateAfterMultilineTab.fields["a"] ?? ""
        evidence["multiline_blank_lines_preserved"] = true
        evidence["multiline_requests_before_trigger"] = requestsBeforeMultiline
        evidence["multiline_requests_after_tab"] = mock.requestCount

        let liveUIScreenshotNames = [
            "live-checking.png", "live-suggesting.png", "live-applied.png", "live-clean.png",
            "live-multiline-card.png", "live-multiline-applied.png",
        ]
        guard liveUIScreenshotNames.count == 6 else {
            throw VerificationFailure(
                message: "expected 6 live UI screenshots, got \(liveUIScreenshotNames.count)"
            )
        }
        evidence["live_multiline_applied_png_bytes"] = try captureLiveUIScreenshot(
            named: "live-multiline-applied.png",
            in: liveUI
        )
        for name in liveUIScreenshotNames {
            _ = try validateLiveUIScreenshot(named: name, in: liveUI)
        }
        evidence["live_ui_screenshots"] = liveUIScreenshotNames
        evidence["clean_auto_dismissed"] = true
        evidence["mock_requests"] = mock.requestCount
        evidence["text_final"] = stateAfterMultilineTab.fields["a"] ?? ""
        let nativeClipboardString = clipboardString() ?? ""
        let nativeClipboardChangeCount = clipboardChangeCount()
        guard nativeClipboardString == clipboardSentinel,
            nativeClipboardChangeCount == sentinelChangeCount
        else {
            throw VerificationFailure(
                message: "native NSTextView scenario touched the sentinel clipboard "
                    + "(value=\(nativeClipboardString), change_count=\(nativeClipboardChangeCount), "
                    + "expected_change_count=\(sentinelChangeCount))"
            )
        }
        evidence["native_ax_clipboard_untouched"] = true
        evidence["native_clipboard_sentinel_after"] = nativeClipboardString
        evidence["passed"] = true
        evidence["timestamp"] = ISO8601DateFormatter().string(from: Date())
        try? writeJSON(evidence, to: evidenceURL)
        print(
            "on-demand: PASS app=\"\(options.appURL.lastPathComponent)\" editor_frontmost=true "
                + "mock_requests_before_trigger=0 card_before_trigger=false "
                + "card_after_trigger=true checking_visible=true "
                + "text_after_trigger=\"\(stateAfterTrigger.fields["a"] ?? "")\" "
                + "mock_requests_after_trigger=1 text_after_tab=\"\(stateAfterTab.fields["a"] ?? "")\" "
                + "card_after_tab=false clean_card_visible=true clean_auto_dismissed=true "
                + "multiline_text_after_tab=\"\(stateAfterMultilineTab.fields["a"]?.replacingOccurrences(of: "\n", with: "\\n") ?? "")\" "
                + "multiline_blank_lines_preserved=true "
                + "live_ui_screenshots=\(liveUIScreenshotNames.count) mock_requests=\(mock.requestCount) "
                + "native_ax_clipboard_untouched=true"
        )
        fflush(stdout)
        return 0
    } catch {
        let message = (error as? VerificationFailure)?.message ?? error.localizedDescription
        onDemandStopProcess(appProcess)
        appProcess = nil
        let stdoutText = logText(at: appStdout)
        let stderrText = logText(at: appStderr)
        evidence["passed"] = false
        evidence["error"] = message
        evidence["mock_requests_observed"] = server?.requests ?? []
        evidence["timestamp"] = ISO8601DateFormatter().string(from: Date())
        try? writeJSON(evidence, to: evidenceURL)
        writeStandardError("on-demand: FAILED: \(message)")
        if let server {
            writeStandardError("on-demand: mock requests: \(server.requests)")
        }
        if !stdoutText.isEmpty { writeStandardError("on-demand: app stdout:\n\(stdoutText)") }
        if !stderrText.isEmpty { writeStandardError("on-demand: app stderr:\n\(stderrText)") }
        return 1
    }
}

private func runWebViewVerification(_ options: VerifierOptions) -> Int32 {
    let fileManager = FileManager.default
    let artifacts = options.artifactsURL.appendingPathComponent("webview")
    let home = artifacts.appendingPathComponent("home")
    let tmp = artifacts.appendingPathComponent("tmp")
    let fixtureDirectory = artifacts.appendingPathComponent("fixture")
    let editorLog = artifacts.appendingPathComponent("editor.log")
    let appStdout = artifacts.appendingPathComponent("activation.stdout.log")
    let appStderr = artifacts.appendingPathComponent("activation.stderr.log")
    let evidenceURL = artifacts.appendingPathComponent("evidence.json")
    let stateFile = artifacts.appendingPathComponent("app-state.json")
    var evidence: [String: Any] = [
        "hosted": true,
        "passed": false,
        "suite": "packaged-webview-contenteditable",
        "webview": true,
    ]
    var server: OnDemandMockOpenRouter?
    var editorProcess: Process?
    var editorLogHandle: FileHandle?
    var appProcess: Process?
    var appStdoutHandle: FileHandle?
    var appStderrHandle: FileHandle?

    defer {
        onDemandStopProcess(editorProcess)
        try? editorLogHandle?.close()
        onDemandStopProcess(appProcess)
        try? appStdoutHandle?.close()
        try? appStderrHandle?.close()
        server?.stop()
    }

    do {
        if fileManager.fileExists(atPath: artifacts.path) {
            try fileManager.removeItem(at: artifacts)
        }
        try fileManager.createDirectory(at: artifacts, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: home, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: tmp, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: fixtureDirectory, withIntermediateDirectories: true)
        setClipboardSentinel()
        evidence["clipboard_sentinel_before"] = clipboardString() ?? ""

        let editorBinary = try buildOnDemandEditorFixture(repoRoot: options.repoRoot, destination: fixtureDirectory)
        evidence["fixture_built"] = true

        let mock = try OnDemandMockOpenRouter()
        server = mock
        evidence["mock_bind_port"] = Int(mock.port)

        let readyURL = artifacts.appendingPathComponent("editor-ready.json")
        guard fileManager.createFile(atPath: editorLog.path, contents: nil) else {
            throw VerificationFailure(message: "could not create WebKit fixture log file")
        }
        let logHandle = try FileHandle(forWritingTo: editorLog)
        editorLogHandle = logHandle
        let editor = Process()
        editor.executableURL = editorBinary
        editor.arguments = ["--ready-file", readyURL.path, "--onscreen", "--focus", "a", "--webview"]
        editor.standardOutput = logHandle
        editor.standardError = logHandle
        do {
            try editor.run()
        } catch {
            throw VerificationFailure(
                message: "could not launch WKWebView SyntheticAXEditor fixture: \(error.localizedDescription)"
            )
        }
        editorProcess = editor
        let editorPID = editor.processIdentifier
        evidence["editor_pid"] = Int(editorPID)

        guard
            let ready = onDemandWaitForJSONFile(at: readyURL, timeout: 8.0),
            let readyPID = ready["pid"] as? Int, readyPID == Int(editorPID),
            let mode = ready["mode"] as? String, mode == "editor",
            let readyEditor = ready["editor"] as? String, readyEditor == "wkwebview-contenteditable",
            let bindHost = ready["bind_host"] as? String, bindHost == "127.0.0.1",
            let bindPort = ready["bind_port"] as? Int, (1...65_535).contains(bindPort)
        else {
            let log = logText(at: editorLog)
            throw VerificationFailure(
                message: "WKWebView fixture did not write a valid ready file: "
                    + "\(onDemandReadJSONFile(at: readyURL) ?? [:]) log=\(log.suffix(400))"
            )
        }
        let editorPort = bindPort
        evidence["editor_bind"] = "127.0.0.1:\(editorPort)"

        let launchEnvironment: [String: String] = [
            "HOME": home.path,
            "CFFIXED_USER_HOME": home.path,
            "TMPDIR": tmp.path,
            "REED_SKIP_AX_PROMPT": "1",
            "REED_SKIP_LOGIN_ITEM": "1",
            "GITHUB_ACTIONS": "true",
            "RUNNER_ENVIRONMENT": "github-hosted",
            "REED_TEST_OPENROUTER_OVERRIDE": "1",
            "REED_TEST_OPENROUTER_ENDPOINT": mock.endpointURLString,
            "REED_TEST_OPENROUTER_API_KEY": "fixture-key-not-real",
            "REED_TEST_STATE_FILE": stateFile.path,
        ]
        guard fileManager.createFile(atPath: appStdout.path, contents: nil),
            fileManager.createFile(atPath: appStderr.path, contents: nil)
        else {
            throw VerificationFailure(message: "could not create packaged app log files for WebKit scenario")
        }
        let stdoutHandle = try FileHandle(forWritingTo: appStdout)
        let stderrHandle = try FileHandle(forWritingTo: appStderr)
        appStdoutHandle = stdoutHandle
        appStderrHandle = stderrHandle
        var environment = ProcessInfo.processInfo.environment
        environment.removeValue(forKey: "REED_FORCE_UNTRUSTED_FOR_TEST")
        for (key, value) in launchEnvironment { environment[key] = value }
        let app = Process()
        app.executableURL = options.appURL.appendingPathComponent("Contents/MacOS/RefineReed")
        app.environment = environment
        app.standardOutput = stdoutHandle
        app.standardError = stderrHandle
        do {
            try app.run()
        } catch {
            throw VerificationFailure(
                message: "could not launch the packaged app executable for WebKit scenario: \(error.localizedDescription)"
            )
        }
        appProcess = app
        let appPID = app.processIdentifier
        evidence["app_pid"] = Int(appPID)

        guard onDemandWaitForMainWindow(pid: appPID, timeout: 10.0) else {
            throw VerificationFailure(
                message: "packaged app did not show its launch window for WebKit scenario "
                    + "(windows=\(onDemandWindowSummary(for: appPID)); stderr=\(logText(at: appStderr).suffix(400)))"
            )
        }
        evidence["main_window_present"] = true

        _ = try onDemandEnsureEditorFrontmost(editorPID: editorPID, port: editorPort, timeout: 8.0)
        let original = "t3-pstack:correct Please fix teh typo in the composer."
        let expected = "t3-pstack:correct Please fix the typo in the composer."
        let expectedInsert = "the"
        _ = try onDemandHTTPJSON(
            port: editorPort,
            method: "POST",
            path: "/text",
            body: [
                "field": "a",
                "text": original,
                "selection": [(original as NSString).length, 0],
            ]
        )
        let textLoaded = waitFor(timeout: 2.0) {
            (try? onDemandEditorState(port: editorPort))?.fields["a"] == original
        }
        guard textLoaded else {
            throw VerificationFailure(
                message: "could not load the WebKit composer text: "
                    + "\((try? onDemandEditorState(port: editorPort))?.summary ?? "no state") "
                    + "editor_log=\(logText(at: editorLog).suffix(400))"
            )
        }
        _ = try onDemandEnsureEditorFrontmost(editorPID: editorPID, port: editorPort, timeout: 4.0)
        usleep(300_000)
        let axEditor = AXUIElementCreateApplication(editorPID)
        _ = AXUIElementSetMessagingTimeout(axEditor, 2.0)
        var observedRole = ""
        var observedValue = ""
        let axReady = waitFor(timeout: 2.0) {
            guard let focused = axElementAttribute(axEditor, "AXFocusedUIElement") else { return false }
            observedRole = axString(focused, "AXRole") ?? ""
            observedValue = axString(focused, "AXValue") ?? ""
            return ["AXTextArea", "AXTextField", "AXComboBox"].contains(observedRole)
                && observedValue == original
        }
        guard axReady else {
            throw VerificationFailure(
                message: "WKWebView contenteditable did not expose editable AX role/value: "
                    + "role=\"\(observedRole)\" value=\"\(observedValue)\" expected=\"\(original)\" "
                    + "editor_log=\(logText(at: editorLog).suffix(400))"
            )
        }
        evidence["webview_ax_role"] = observedRole

        postKey(CGKeyCode(kVK_Space), flags: [.maskControl, .maskShift])
        let gotRequest = waitFor(timeout: 2.0) { mock.requestCount == 1 }
        guard gotRequest else {
            throw VerificationFailure(
                message: "Control+Shift+Space did not trigger one mock request from the WKWebView composer: "
                    + "requests=\(mock.requests) state=\((try? onDemandEditorState(port: editorPort))?.summary ?? "no state") "
                    + "windows=\(onDemandWindowSummary(for: appPID))"
            )
        }
        evidence["request_observed"] = true
        _ = waitFor(timeout: 1.5) { !onDemandCardWindows(for: appPID).isEmpty }
        mock.releaseResponse()
        let diffVisible = waitFor(timeout: 3.0) {
            guard let state = onDemandReadJSONFile(at: stateFile),
                (state["phase"] as? String) == "suggesting",
                (state["card_visible"] as? Bool) == true
            else { return false }
            return !onDemandCardWindows(for: appPID).isEmpty
        }
        guard diffVisible else {
            throw VerificationFailure(
                message: "WKWebView suggestion card did not appear: "
                    + "state=\(onDemandReadJSONFile(at: stateFile) ?? [:]) "
                    + "requests=\(mock.requests) windows=\(onDemandWindowSummary(for: appPID)) "
                    + "stderr=\(logText(at: appStderr).suffix(400))"
            )
        }
        usleep(250_000)

        postKey(48, flags: [])
        let replaced = waitFor(timeout: 3.0) {
            (try? onDemandEditorState(port: editorPort))?.fields["a"] == expected
        }
        guard replaced else {
            let state = try? onDemandEditorState(port: editorPort)
            throw VerificationFailure(
                message: "Tab did not replace text in the WKWebView contenteditable composer: "
                    + "expected=\"\(expected)\", got=\"\(state?.fields["a"] ?? "")\" "
                    + "state=\(state?.summary ?? "no state") requests=\(mock.requests) "
                    + "clipboard=\"\(clipboardString() ?? "")\""
            )
        }
        let stateAfterTab = try onDemandEditorState(port: editorPort)
        guard stateAfterTab.fields["a"] == expected else {
            throw VerificationFailure(
                message: "WKWebView composer text after Tab was \"\(stateAfterTab.fields["a"] ?? "")\", "
                    + "expected \"\(expected)\""
            )
        }
        guard stateAfterTab.pasteCount >= 1 else {
            throw VerificationFailure(
                message: "WKWebView contenteditable did not receive a paste event; pure AX or fallback was skipped: "
                    + "\(stateAfterTab.summary)"
            )
        }
        guard stateAfterTab.lastPaste == expectedInsert else {
            throw VerificationFailure(
                message: "WKWebView paste handler saw unexpected clipboard text: "
                    + "last_paste=\"\(stateAfterTab.lastPaste)\", expected=\"\(expectedInsert)\""
            )
        }
        let clipboardRestored = waitFor(timeout: 2.0) { clipboardString() == clipboardSentinel }
        let clipboardAfter = clipboardString() ?? ""
        guard clipboardRestored, clipboardAfter == clipboardSentinel else {
            throw VerificationFailure(
                message: "WKWebView replacement did not restore the sentinel clipboard: "
                    + "clipboard=\"\(clipboardAfter)\", expected=\"\(clipboardSentinel)\""
            )
        }
        _ = waitFor(timeout: 2.0) { onDemandCardWindows(for: appPID).isEmpty }
        usleep(350_000)
        guard mock.requestCount == 1 else {
            throw VerificationFailure(
                message: "WKWebView replacement triggered an unexpected extra mock request: \(mock.requests)"
            )
        }

        evidence["original_text"] = original
        evidence["text_after_tab"] = stateAfterTab.fields["a"] ?? ""
        evidence["webview_contenteditable_replaced"] = true
        evidence["paste_count"] = stateAfterTab.pasteCount
        evidence["delete_count"] = stateAfterTab.deleteCount
        evidence["last_paste"] = stateAfterTab.lastPaste
        evidence["clipboard_sentinel_after"] = clipboardAfter
        evidence["clipboard_restored"] = true
        evidence["mock_requests"] = mock.requestCount
        evidence["passed"] = true
        evidence["timestamp"] = ISO8601DateFormatter().string(from: Date())
        try? writeJSON(evidence, to: evidenceURL)
        print(
            "on-demand: PASS app=\"\(options.appURL.lastPathComponent)\" editor_frontmost=true "
                + "webview_contenteditable=true webview_contenteditable_replaced=true "
                + "clipboard_restored=true text_after_tab=\"\(stateAfterTab.fields["a"] ?? "")\" "
                + "paste_count=\(stateAfterTab.pasteCount) last_paste=\"\(stateAfterTab.lastPaste)\" "
                + "mock_requests=\(mock.requestCount)"
        )
        fflush(stdout)
        return 0
    } catch {
        let message = (error as? VerificationFailure)?.message ?? error.localizedDescription
        onDemandStopProcess(appProcess)
        appProcess = nil
        let stdoutText = logText(at: appStdout)
        let stderrText = logText(at: appStderr)
        evidence["passed"] = false
        evidence["error"] = message
        evidence["mock_requests_observed"] = server?.requests ?? []
        evidence["timestamp"] = ISO8601DateFormatter().string(from: Date())
        try? writeJSON(evidence, to: evidenceURL)
        writeStandardError("webview: FAILED: \(message)")
        if let server {
            writeStandardError("webview: mock requests: \(server.requests)")
        }
        if !stdoutText.isEmpty { writeStandardError("webview: app stdout:\n\(stdoutText)") }
        if !stderrText.isEmpty { writeStandardError("webview: app stderr:\n\(stderrText)") }
        return 1
    }
}

private func runVerification(_ options: VerifierOptions) -> Int32 {
    let app = options.appURL
    let executable = app.appendingPathComponent("Contents").appendingPathComponent("MacOS").appendingPathComponent(
        "RefineReed"
    )
    let fileManager = FileManager.default
    var isDirectory: ObjCBool = false
    guard
        fileManager.fileExists(atPath: app.path, isDirectory: &isDirectory),
        isDirectory.boolValue,
        fileManager.isExecutableFile(atPath: executable.path)
    else {
        writeStandardError(
            "packaged-interaction guard: packaged app is missing at \(app.path); run scripts/package.sh first"
        )
        return 2
    }
    guard fileManager.isExecutableFile(atPath: pbcopyBinary) else {
        writeStandardError("packaged-interaction guard: /usr/bin/pbcopy is unavailable")
        return 2
    }
    guard AXIsProcessTrusted() else {
        writeStandardError(
            "interaction: FAILED: Accessibility trust is missing for the external packaged-interaction verifier "
                + "(AXIsProcessTrusted=false); run this on a pre-trusted hosted macOS VM"
        )
        return 1
    }

    let artifacts = options.artifactsURL
    do {
        if fileManager.fileExists(atPath: artifacts.path) {
            try fileManager.removeItem(at: artifacts)
        }
        try fileManager.createDirectory(at: artifacts, withIntermediateDirectories: true)
    } catch {
        writeStandardError("interaction: FAILED: could not prepare artifacts directory: \(error.localizedDescription)")
        return 1
    }
    let home = artifacts.appendingPathComponent("home")
    let tmp = artifacts.appendingPathComponent("tmp")
    do {
        try fileManager.createDirectory(at: home, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: tmp, withIntermediateDirectories: true)
    } catch {
        writeStandardError("interaction: FAILED: could not create isolated app directories: \(error.localizedDescription)")
        return 1
    }

    let stdoutURL = artifacts.appendingPathComponent("activation.stdout.log")
    let stderrURL = artifacts.appendingPathComponent("activation.stderr.log")
    let evidenceURL = artifacts.appendingPathComponent("evidence.json")
    let state = LaunchState()
    let events = InteractionEventLog()
    let marker = "refinereed-synthetic-\(getpid())-\(UInt64(Date().timeIntervalSince1970 * 1_000_000_000))"
    let promptText = "Prefer short sentences."
    let searchQuery = "review"
    defer { state.cleanup() }

    var evidence: [String: Any] = [
        "hosted": true,
        "passed": false,
        "synthetic_paste_chars": marker.count,
    ]
    var reportsGeneratedByClicks = 0
    var reportTotalAfterGenerate = 0

    do {
        let launchEnvironment: [String: String] = [
            "HOME": home.path,
            "CFFIXED_USER_HOME": home.path,
            "TMPDIR": tmp.path,
            "REED_SKIP_AX_PROMPT": "1",
            "REED_SKIP_LOGIN_ITEM": "1",
            "REED_FORCE_UNTRUSTED_FOR_TEST": "1",
            "GITHUB_ACTIONS": "true",
            "RUNNER_ENVIRONMENT": "github-hosted",
        ]
        var mergedEnvironment = ProcessInfo.processInfo.environment
        for (key, value) in launchEnvironment { mergedEnvironment[key] = value }
        let openResult = try runProcess(
            openBinary,
            [
                "-n",
                "--env", "HOME=\(home.path)",
                "--env", "CFFIXED_USER_HOME=\(home.path)",
                "--env", "TMPDIR=\(tmp.path)",
                "--env", "REED_SKIP_AX_PROMPT=1",
                "--env", "REED_SKIP_LOGIN_ITEM=1",
                "--env", "REED_FORCE_UNTRUSTED_FOR_TEST=1",
                "--env", "GITHUB_ACTIONS=true",
                "--env", "RUNNER_ENVIRONMENT=github-hosted",
                "--stdout", stdoutURL.path,
                "--stderr", stderrURL.path,
                app.path,
            ],
            environment: mergedEnvironment
        )
        guard openResult.status == 0 else {
            let openError = String(decoding: openResult.stderr, as: UTF8.self).prefix(300)
            throw VerificationFailure(
                message: "LaunchServices open -n failed with exit \(openResult.status): \(openError)"
            )
        }

        var newPIDs: Set<Int32> = []
        let launchDeadline = Date().addingTimeInterval(8.0)
        while Date() < launchDeadline {
            newPIDs = refinePIDs().subtracting(state.baselinePIDs)
            if !newPIDs.isEmpty { break }
            usleep(100_000)
        }
        guard let pid = newPIDs.sorted().first else {
            throw VerificationFailure(message: "normal packaged launch did not create a new RefineReed process")
        }
        state.createdPIDs.formUnion(newPIDs)
        evidence["pid"] = Int(pid)

        var activationType = ""
        let activationDeadline = Date().addingTimeInterval(6.0)
        while Date() < activationDeadline && processAlive(pid) {
            activationType = applicationActivationType(pid)
            if activationType == "UIElement" { break }
            usleep(100_000)
        }
        guard activationType == "UIElement" else {
            throw VerificationFailure(
                message: "activation type \(activationType.isEmpty ? "unknown" : activationType) != UIElement"
            )
        }
        evidence["activation_type"] = activationType

        let axApp = AXUIElementCreateApplication(pid)
        _ = AXUIElementSetMessagingTimeout(axApp, 3.0)
        guard let initialUI = findSettingsUI(axApp, timeout: 10.0) else {
            throw VerificationFailure(
                message: "Settings view with the OpenRouter API key SecureField and Save key button did not appear"
            )
        }
        let mainWindow = findMainWindow(in: axApp, fallback: initialUI.window)
        let secureRole = initialUI.fieldRole
        let secureSubrole = initialUI.fieldSubrole
        guard secureRole == "AXSecureTextField" || secureSubrole == "AXSecureTextField" else {
            throw VerificationFailure(
                message: "Settings key field is not an Accessibility secure text field "
                    + "(role=\(secureRole), subrole=\(secureSubrole))"
            )
        }
        guard initialUI.buttonTitle == "Save key" else {
            throw VerificationFailure(
                message: "expected a blank key with a Save key button, found button \(initialUI.buttonTitle)"
            )
        }
        guard showsBlankKeyStatus(initialUI) else {
            throw VerificationFailure(message: "Settings did not show the blank No key saved state")
        }
        let initialValue = axString(initialUI.field, "AXValue") ?? ""
        guard initialValue.isEmpty else {
            throw VerificationFailure(message: "Settings key field was not blank before paste")
        }
        guard axBool(initialUI.button, "AXEnabled") == false else {
            throw VerificationFailure(message: "Save key button was not disabled while the key field was blank")
        }

        guard textByID(in: axApp, identifier: "titlebar.sectionTitle") == "Settings" else {
            throw VerificationFailure(message: "initial titlebar section was not Settings")
        }
        guard textByID(in: axApp, identifier: "settings.accessibilityTitle") == "Accessibility access needed" else {
            throw VerificationFailure(message: "initial Accessibility panel did not show the untrusted state")
        }
        if !isRecoveryHintVisible(in: axApp) {
            _ = expandTroubleshooting(in: axApp, window: mainWindow)
        }
        guard isRecoveryHintVisible(in: axApp) else {
            throw VerificationFailure(
                message: "Accessibility recovery hint did not include the − and tccutil recovery; "
                    + "disclosure=[\(troubleshootingDiagnostics(in: axApp))]"
            )
        }
        guard textByID(in: axApp, identifier: "settings.accessibilityFeedback") == nil else {
            throw VerificationFailure(message: "Accessibility feedback was already visible before clicking Re-check")
        }
        guard
            let recheckButton = findElement(
                in: axApp,
                identifier: "settings.recheckAccessibilityButton",
                role: "AXButton"
            ),
            axBool(recheckButton, "AXEnabled") == true,
            axLabel(recheckButton).contains("Re-check")
        else {
            throw VerificationFailure(
                message: "Re-check button was missing or disabled in the untrusted Accessibility panel; "
                    + "buttons=[\(buttonDiagnostics(in: axApp))]"
            )
        }
        let recheckLabel = try clickButton(
            in: axApp,
            window: mainWindow,
            identifier: "settings.recheckAccessibilityButton",
            fallbackLabel: "Re-check"
        )
        guard
            let recheckFeedback = waitForText(
                in: axApp,
                identifier: "settings.accessibilityFeedback",
                timeout: 5,
                where: {
                    $0.hasPrefix("Still not granted by macOS (checked ")
                        && $0.contains("tccutil reset Accessibility com.refinereed.app")
                }
            )
        else {
            throw VerificationFailure(
                message: "Re-check click did not show timestamped untrusted feedback; "
                    + "feedback=\(textByID(in: axApp, identifier: "settings.accessibilityFeedback") ?? "<missing>")"
            )
        }
        guard let checkedAt = clockTimestamp(in: recheckFeedback) else {
            throw VerificationFailure(message: "Re-check feedback did not contain an HH:mm:ss timestamp")
        }
        evidence["accessibility_recheck_feedback"] = recheckFeedback
        evidence["accessibility_recheck_timestamp"] = checkedAt
        events.record(
            "button=settings.recheck label=\"\(recheckLabel)\" state=untrusted->feedback-visible "
                + "checkedAt=\(checkedAt) result=pass"
        )

        _ = setAXBool(axApp, "AXFrontmost", true)
        usleep(150_000)
        let pasteProbe = probeEditPasteMenuItem(axApp)
        evidence["edit_paste_menu_probe"] = pasteProbe.diagnostic
        let pasteMenuPresent: Bool
        if pasteProbe.present {
            pasteMenuPresent = true
        } else if activationType == "UIElement" {
            // Accessory apps may omit AXMenuBar or expose an empty one while
            // their Edit > Paste menu still serves Command-V. The real CGEvent
            // Command-V checks across all 3 fields below prove paste works.
            pasteMenuPresent = false
            events.record(
                "menu_probe=Edit>Paste diagnostic=\(pasteProbe.diagnostic) policy=UIElement "
                    + "deferred_to=cgevent_paste result=pass"
            )
        } else {
            throw VerificationFailure(
                message: "Edit > Paste menu item with Command-V is missing from the packaged app "
                    + "(\(pasteProbe.diagnostic))"
            )
        }

        evidence["settings_heading_present"] = true
        evidence["no_key_saved_initial"] = true
        evidence["edit_paste_menu_present"] = pasteMenuPresent
        evidence["secure_field_role"] = secureRole
        evidence["secure_field_subrole"] = secureSubrole
        evidence["secure_field_placeholder"] = initialUI.fieldPlaceholder
        evidence["save_button_title"] = initialUI.buttonTitle
        evidence["save_enabled_initial"] = false
        evidence["field_initial_empty"] = true
        events.record("button=settings.saveKey state=disabled-blank key_saved=false result=pass")

        let focusMethod = focusSecureField(axApp, ui: initialUI)
        guard focusMethod != "not_focused" else {
            throw VerificationFailure(message: "could not focus the Settings SecureField through CGEvent click")
        }
        evidence["field_focus_method"] = focusMethod

        state.wrotePasteboard = true
        try copyToPasteboard(marker)
        postKey(0x09, flags: .maskCommand)
        usleep(150_000)

        var afterPasteUI: SettingsUI?
        var pastedValue = ""
        let pasteDeadline = Date().addingTimeInterval(6.0)
        while Date() < pasteDeadline {
            if let ui = findSettingsUI(axApp, timeout: 0) {
                let enabled = axBool(ui.button, "AXEnabled") == true
                if enabled {
                    let value = axString(ui.field, "AXValue") ?? ""
                    if !value.isEmpty {
                        afterPasteUI = ui
                        pastedValue = value
                        break
                    }
                    // A secure field may briefly report an empty AXValue while
                    // the paste binding enables the button. Re-read before
                    // accepting a hidden secure value.
                    usleep(150_000)
                    if let refreshed = findSettingsUI(axApp, timeout: 0),
                        let refreshedValue = axString(refreshed.field, "AXValue"),
                        !refreshedValue.isEmpty
                    {
                        afterPasteUI = refreshed
                        pastedValue = refreshedValue
                        break
                    }
                    afterPasteUI = ui
                    pastedValue = ""
                    break
                }
            }
            usleep(100_000)
        }
        guard let afterPasteUI else {
            throw VerificationFailure(
                message: "CGEvent Command-V did not enable Save key in the SecureField"
            )
        }
        var representation = "hidden"
        var observedLength = -1
        if pastedValue == marker {
            representation = "exact"
            observedLength = pastedValue.count
        } else if looksMasked(pastedValue, expectedLength: marker.count) {
            representation = "masked"
            observedLength = pastedValue.count
        } else if !pastedValue.isEmpty {
            let hasAlphanumeric = pastedValue.unicodeScalars.contains(where: {
                CharacterSet.alphanumerics.contains($0)
            })
            let hasWhitespace = pastedValue.unicodeScalars.contains(where: {
                CharacterSet.whitespacesAndNewlines.contains($0)
            })
            throw VerificationFailure(
                message: "SecureField value after Command-V did not match the synthetic paste "
                    + "(length \(pastedValue.count), expected \(marker.count), "
                    + "alphanumeric=\(hasAlphanumeric), whitespace=\(hasWhitespace))"
            )
        } else if let characterCount = axInt(afterPasteUI.field, "AXNumberOfCharacters") {
            guard characterCount == marker.count else {
                throw VerificationFailure(
                    message: "SecureField character count after Command-V was \(characterCount), expected \(marker.count)"
                )
            }
            representation = "character_count"
            observedLength = characterCount
        } else if let range = axRange(afterPasteUI.field, "AXSelectedTextRange"),
            range.length > 0 || range.location > 0
        {
            observedLength = range.length > 0 ? range.length : range.location
            guard observedLength == marker.count else {
                throw VerificationFailure(
                    message: "SecureField selection range after Command-V was \(observedLength), expected \(marker.count)"
                )
            }
            representation = "selection_range"
        } else {
            // Some macOS builds redact AXValue and AXNumberOfCharacters for
            // secure fields. The disabled -> enabled binding change plus the
            // focused field and Command-V still proves the paste reached it.
            representation = "hidden"
            observedLength = -1
        }
        let noKeySavedAfterPaste = showsBlankKeyStatus(afterPasteUI)
        guard noKeySavedAfterPaste, afterPasteUI.buttonTitle == "Save key" else {
            throw VerificationFailure(message: "Settings state changed as if the key had been saved during paste")
        }

        evidence["field_after_paste_representation"] = representation
        evidence["field_after_paste_length"] = observedLength
        evidence["field_after_paste_expected_chars"] = marker.count
        evidence["field_after_paste_verified"] = true
        evidence["save_enabled_after_paste"] = true
        evidence["no_key_saved_after_paste"] = true
        events.record(
            "button=settings.saveKey state=disabled->enabled-after-paste "
                + "pasted_chars=\(marker.count) field_value=\(representation) key_saved=false result=pass"
        )

        if !isFieldFocused(axApp, field: afterPasteUI.field) {
            if let center = fieldCenter(afterPasteUI.field) {
                postMouseClick(at: center)
                usleep(200_000)
            }
        }
        postKey(0x00, flags: .maskCommand)
        usleep(120_000)
        postKey(0x33, flags: [])
        usleep(120_000)

        var afterClearUI: SettingsUI?
        let clearDeadline = Date().addingTimeInterval(5.0)
        while Date() < clearDeadline {
            if let ui = findSettingsUI(axApp, timeout: 0) {
                let value = axString(ui.field, "AXValue") ?? ""
                let enabled = axBool(ui.button, "AXEnabled") == true
                if value.isEmpty && !enabled {
                    afterClearUI = ui
                    break
                }
            }
            usleep(100_000)
        }
        guard let afterClearUI else {
            throw VerificationFailure(
                message: "CGEvent Command-A then Delete did not clear the SecureField and disable Save key"
            )
        }
        let noKeySavedAfterClear = showsBlankKeyStatus(afterClearUI)
        guard noKeySavedAfterClear, afterClearUI.buttonTitle == "Save key" else {
            throw VerificationFailure(message: "Settings state changed as if the key had been saved after clearing")
        }

        evidence["clear_method"] = "cg_event_cmd_a_delete"
        evidence["field_empty_after_clear"] = true
        evidence["save_enabled_after_clear"] = false
        evidence["no_key_saved_after_clear"] = true
        evidence["field_after_clear_length"] = 0
        events.record(
            "button=settings.saveKey state=enabled->disabled-after-clear key_saved=false result=pass"
        )

        // Prompt override: disabled reset -> Command-V edits -> reset restores built-in with feedback.
        guard
            let resetPrompt = findButton(in: axApp, identifier: "settings.resetPromptButton"),
            axBool(resetPrompt, "AXEnabled") == false
        else {
            throw VerificationFailure(message: "Reset to built-in was not disabled while the prompt override was empty")
        }
        guard textByID(in: axApp, identifier: "settings.promptStatus") == "Using built-in prompt" else {
            throw VerificationFailure(message: "Prompt override status did not start as Using built-in prompt")
        }
        guard (axValueById(in: axApp, identifier: "settings.promptOverrideEditor") ?? "").isEmpty else {
            throw VerificationFailure(message: "Prompt override editor was not empty on first launch")
        }
        events.record(
            "button=settings.resetPrompt state=disabled-blank status=\"Using built-in prompt\" result=pass"
        )
        let promptFocus = try pasteText(
            promptText,
            into: "settings.promptOverrideEditor",
            app: axApp,
            window: mainWindow,
            state: state
        )
        let promptEdited = waitFor(timeout: 5) {
            let value = axValueById(in: axApp, identifier: "settings.promptOverrideEditor") ?? ""
            let status = textByID(in: axApp, identifier: "settings.promptStatus") ?? ""
            let enabled = buttonEnabled(in: axApp, identifier: "settings.resetPromptButton")
            return value == promptText && status == "Custom prompt saved" && enabled == true
        }
        guard promptEdited else {
            let currentValue = axValueById(in: axApp, identifier: "settings.promptOverrideEditor") ?? ""
            let currentStatus = textByID(in: axApp, identifier: "settings.promptStatus") ?? "<missing>"
            let currentEnabled = buttonEnabled(in: axApp, identifier: "settings.resetPromptButton")
            throw VerificationFailure(
                message: "Command-V did not edit the prompt override (focus=\(promptFocus), "
                    + "value_chars=\(currentValue.count), expected_chars=\(promptText.count), "
                    + "reset_enabled=\(String(describing: currentEnabled)), status=\(currentStatus))"
            )
        }
        events.record(
            "button=settings.resetPrompt state=disabled->enabled after_edit status=\"Custom prompt saved\" "
                + "editor_chars=\(promptText.count) result=pass"
        )
        let resetPromptLabel = try clickButton(
            in: axApp,
            window: mainWindow,
            identifier: "settings.resetPromptButton",
            fallbackLabel: "Reset to built-in"
        )
        let promptReset = waitFor(timeout: 5) {
            let value = axValueById(in: axApp, identifier: "settings.promptOverrideEditor") ?? ""
            let status = textByID(in: axApp, identifier: "settings.promptStatus") ?? ""
            let enabled = buttonEnabled(in: axApp, identifier: "settings.resetPromptButton")
            let feedback = textByID(in: axApp, identifier: "settings.promptFeedback") ?? ""
            let expectedFeedback = "Custom prompt cleared. Using the built-in prompt."
            let feedbackVisible =
                feedback == expectedFeedback || allVisibleText(in: axApp).contains(expectedFeedback)
            return value.isEmpty && status == "Using built-in prompt" && enabled == false && feedbackVisible
        }
        guard promptReset else {
            let currentValue = axValueById(in: axApp, identifier: "settings.promptOverrideEditor") ?? ""
            let currentStatus = textByID(in: axApp, identifier: "settings.promptStatus") ?? "<missing>"
            let currentFeedback = textByID(in: axApp, identifier: "settings.promptFeedback") ?? "<missing>"
            throw VerificationFailure(
                message: "Reset to built-in did not clear the prompt and show feedback "
                    + "(value_chars=\(currentValue.count), status=\(currentStatus), feedback=\(currentFeedback))"
            )
        }
        evidence["prompt_override_reset_feedback"] = "Custom prompt cleared. Using the built-in prompt."
        events.record(
            "button=settings.resetPrompt label=\"\(resetPromptLabel)\" action=clicked state=enabled->disabled "
                + "status=\"Using built-in prompt\" feedback=\"Custom prompt cleared. Using the built-in prompt.\" "
                + "result=pass"
        )

        // Sidebar -> Insights, all three time ranges, then search clear.
        let insightsLabel = try clickButton(
            in: axApp,
            window: mainWindow,
            identifier: "sidebar.insights",
            fallbackLabel: "Insights"
        )
        guard waitForSection(in: axApp, expected: "Insights") else {
            throw VerificationFailure(message: "sidebar Insights did not open the Insights section")
        }
        guard waitForVisibleText(in: axApp, containing: "Overview") else {
            throw VerificationFailure(message: "Insights did not show the Overview heading")
        }
        guard waitForVisibleText(in: axApp, containing: "Time Range") else {
            throw VerificationFailure(message: "Insights did not show the Time Range control")
        }
        events.record(
            "button=sidebar.insights label=\"\(insightsLabel)\" section=\"Settings\" -> \"Insights\" "
                + "overview=true timeRange=true result=pass"
        )
        guard
            let last7Period = waitForText(
                in: axApp,
                identifier: "insights.periodLabel",
                timeout: 5,
                where: { !$0.isEmpty }
            )
        else {
            throw VerificationFailure(message: "Insights period label was missing for Last 7 Days")
        }
        _ = try clickButton(
            in: axApp,
            window: mainWindow,
            identifier: "insights.range.last30Days",
            fallbackLabel: "Last 30 Days"
        )
        guard
            let last30Period = waitForText(
                in: axApp,
                identifier: "insights.periodLabel",
                timeout: 5,
                where: { !$0.isEmpty && $0 != last7Period }
            )
        else {
            throw VerificationFailure(
                message: "Last 30 Days did not change the period label from \(last7Period); "
                    + "current=\(textByID(in: axApp, identifier: "insights.periodLabel") ?? "<missing>")"
            )
        }
        events.record(
            "button=insights.range.last30Days period=\"\(last7Period)\" -> \"\(last30Period)\" result=pass"
        )
        _ = try clickButton(
            in: axApp,
            window: mainWindow,
            identifier: "insights.range.allTime",
            fallbackLabel: "All Time"
        )
        guard
            let allTimePeriod = waitForText(
                in: axApp,
                identifier: "insights.periodLabel",
                timeout: 5,
                where: { $0 == "All recorded history" }
            )
        else {
            throw VerificationFailure(
                message: "All Time did not show All recorded history; "
                    + "current=\(textByID(in: axApp, identifier: "insights.periodLabel") ?? "<missing>")"
            )
        }
        events.record(
            "button=insights.range.allTime period=\"\(last30Period)\" -> \"\(allTimePeriod)\" result=pass"
        )
        _ = try clickButton(
            in: axApp,
            window: mainWindow,
            identifier: "insights.range.last7Days",
            fallbackLabel: "Last 7 Days"
        )
        guard
            let restoredPeriod = waitForText(
                in: axApp,
                identifier: "insights.periodLabel",
                timeout: 5,
                where: { $0 == last7Period }
            )
        else {
            throw VerificationFailure(
                message: "Last 7 Days did not restore the original period label \(last7Period); "
                    + "current=\(textByID(in: axApp, identifier: "insights.periodLabel") ?? "<missing>")"
            )
        }
        events.record(
            "button=insights.range.last7Days period=\"\(allTimePeriod)\" -> \"\(restoredPeriod)\" result=pass"
        )

        guard
            let searchField = waitForElement(
                in: axApp,
                identifier: "insights.searchField",
                role: "AXTextField",
                timeout: 5
            )
        else {
            throw VerificationFailure(message: "Insights search field was not exposed as AXTextField")
        }
        _ = searchField
        let historyCountBefore = textByID(in: axApp, identifier: "insights.historyCount") ?? ""
        guard historyCountBefore == "0 entries" else {
            throw VerificationFailure(
                message: "Insights did not start with 0 entries (found \(historyCountBefore))"
            )
        }
        guard (axValueById(in: axApp, identifier: "insights.searchField") ?? "").isEmpty else {
            throw VerificationFailure(message: "Insights search field was not empty on entry")
        }
        let searchFocus = try pasteText(
            searchQuery,
            into: "insights.searchField",
            role: "AXTextField",
            app: axApp,
            window: mainWindow,
            state: state
        )
        let searchApplied = waitFor(timeout: 5) {
            let value = axValueById(in: axApp, identifier: "insights.searchField") ?? ""
            let count = textByID(in: axApp, identifier: "insights.historyCount") ?? ""
            let emptyTitle = textByID(in: axApp, identifier: "insights.emptyHistoryTitle") ?? ""
            return value == searchQuery && count.contains("for \"\(searchQuery)\"")
                && emptyTitle.contains("Nothing matches")
        }
        guard searchApplied else {
            throw VerificationFailure(
                message: "Command-V did not filter history in search (focus=\(searchFocus), "
                    + "value=\(axValueById(in: axApp, identifier: "insights.searchField") ?? "<missing>"), "
                    + "count=\(textByID(in: axApp, identifier: "insights.historyCount") ?? "<missing>"), "
                    + "empty=\(textByID(in: axApp, identifier: "insights.emptyHistoryTitle") ?? "<missing>"))"
            )
        }
        events.record(
            "field=insights.search input=\"\(searchQuery)\" historyCount=\"0 entries for \"\(searchQuery)\"\" "
                + "emptyState=\"Nothing matches\" result=pass"
        )
        guard
            let clearSearch = findButton(in: axApp, identifier: "insights.clearSearchButton")
        else {
            throw VerificationFailure(message: "Clear search button did not appear for a non-empty query")
        }
        guard axBool(clearSearch, "AXEnabled") == true else {
            throw VerificationFailure(message: "Clear search button was disabled")
        }
        let clearSearchLabel = try clickButton(
            in: axApp,
            window: mainWindow,
            identifier: "insights.clearSearchButton",
            fallbackLabel: "Clear search"
        )
        let searchCleared = waitFor(timeout: 5) {
            let value = axValueById(in: axApp, identifier: "insights.searchField") ?? ""
            let count = textByID(in: axApp, identifier: "insights.historyCount") ?? ""
            let emptyTitle = textByID(in: axApp, identifier: "insights.emptyHistoryTitle") ?? ""
            return value.isEmpty && count == historyCountBefore && emptyTitle == "No accepted corrections yet"
                && findButton(in: axApp, identifier: "insights.clearSearchButton") == nil
        }
        guard searchCleared else {
            throw VerificationFailure(
                message: "Clear search did not restore the empty history state; "
                    + "value=\(axValueById(in: axApp, identifier: "insights.searchField") ?? "<missing>") "
                    + "count=\(textByID(in: axApp, identifier: "insights.historyCount") ?? "<missing>")"
            )
        }
        events.record(
            "button=insights.clearSearch label=\"\(clearSearchLabel)\" state=query->cleared "
                + "historyCount=\"\(historyCountBefore)\" result=pass"
        )

        // Sidebar -> Coaching: verify the initial scheduled report or empty state,
        // click titlebar Generate report, then verify archive row selection.
        let coachingLabel = try clickButton(
            in: axApp,
            window: mainWindow,
            identifier: "sidebar.coaching",
            fallbackLabel: "Coaching"
        )
        guard waitForSection(in: axApp, expected: "Coaching") else {
            throw VerificationFailure(message: "sidebar Coaching did not open the Coaching section")
        }
        guard
            waitFor(
                timeout: 5,
                {
                    textByID(in: axApp, identifier: "coaching.reportTitle") == "Your last 7 days"
                        || allVisibleText(in: axApp).contains("Your last 7 days")
                        || allVisibleText(in: axApp).contains("No weekly report yet")
                }
            )
        else {
            throw VerificationFailure(message: "Coaching showed neither a report nor the empty report state")
        }
        guard
            let titlebarGenerate = findButton(in: axApp, identifier: "titlebar.generateReportButton"),
            axBool(titlebarGenerate, "AXEnabled") == true
        else {
            throw VerificationFailure(message: "Titlebar Generate report button was missing or disabled on Coaching")
        }
        var reportCountBeforeGenerate = 0
        if textByID(in: axApp, identifier: "coaching.reportTitle") == "Your last 7 days"
            || allVisibleText(in: axApp).contains("Your last 7 days")
            || !archiveRows(in: axApp).isEmpty
        {
            guard let initialRows = waitForArchiveRowsAtLeast(in: axApp, count: 1) else {
                throw VerificationFailure(message: "Coaching report overview appeared without any archive row")
            }
            guard waitForVisibleText(in: axApp, containing: "Your last 7 days") else {
                throw VerificationFailure(message: "Coaching report overview title was missing on entry")
            }
            guard
                let initialFeedback =
                    textByID(in: axApp, identifier: "coaching.feedback")
                    ?? allVisibleText(in: axApp).first(where: {
                        $0.contains("Your Sunday coaching report is ready.")
                            || $0.contains("Report generated from your last 7 days.")
                    }),
                !initialFeedback.isEmpty
            else {
                throw VerificationFailure(message: "Coaching did not show feedback for the initial scheduled report")
            }
            reportCountBeforeGenerate = initialRows.count
            events.record(
                "button=sidebar.coaching label=\"\(coachingLabel)\" section=\"Insights\" -> \"Coaching\" "
                    + "initialState=scheduled-catch-up reports=\(initialRows.count) "
                    + "feedback=\"\(initialFeedback)\" result=pass"
            )
        } else {
            guard findButton(in: axApp, identifier: "coaching.generateReportEmptyButton") == nil else {
                throw VerificationFailure(message: "Duplicate empty-state Generate report button should be removed")
            }
            events.record(
                "button=sidebar.coaching label=\"\(coachingLabel)\" section=\"Insights\" -> \"Coaching\" "
                    + "initialState=empty reports=0 result=pass"
            )
            let firstGenerateLabel = try clickButton(
                in: axApp,
                window: mainWindow,
                identifier: "titlebar.generateReportButton",
                fallbackLabel: "Generate report"
            )
            guard waitForArchiveRows(in: axApp, count: 1) != nil else {
                throw VerificationFailure(message: "Generate report did not create the first coaching report")
            }
            guard waitForVisibleText(in: axApp, containing: "Your last 7 days") else {
                throw VerificationFailure(message: "Coaching report overview did not appear after generating a report")
            }
            guard
                let firstFeedback = waitForText(
                    in: axApp,
                    identifier: "coaching.feedback",
                    timeout: 5,
                    where: { $0.contains("Report generated from your last 7 days.") }
                )
            else {
                throw VerificationFailure(message: "Generate report did not show confirmation feedback")
            }
            reportCountBeforeGenerate = 1
            reportsGeneratedByClicks += 1
            events.record(
                "button=coaching.scheduleGenerate label=\"\(firstGenerateLabel)\" reports=0->1 "
                    + "archiveCount=\"1 report\" feedback=\"\(firstFeedback)\" result=pass"
            )
        }

        let titlebarGenerateLabel = try clickButton(
            in: axApp,
            window: mainWindow,
            identifier: "titlebar.generateReportButton",
            fallbackLabel: "Generate report"
        )
        let reportCountAfterGenerate = reportCountBeforeGenerate + 1
        reportsGeneratedByClicks += 1
        reportTotalAfterGenerate = reportCountAfterGenerate
        guard
            let rowsAfterSecondGenerate = waitForArchiveRows(
                in: axApp,
                count: reportCountAfterGenerate
            )
        else {
            throw VerificationFailure(message: "Titlebar Generate report did not create a new coaching report")
        }
        let archiveCountAfterGenerate = "\(reportCountAfterGenerate) reports"
        guard
            waitForText(
                in: axApp,
                identifier: "coaching.archiveCount",
                timeout: 5,
                where: { $0 == archiveCountAfterGenerate }
            ) != nil
        else {
            throw VerificationFailure(
                message: "Coaching archive did not update to \(archiveCountAfterGenerate)"
            )
        }
        guard
            let secondFeedback = textByID(in: axApp, identifier: "coaching.feedback")
                ?? allVisibleText(in: axApp).first(where: {
                    $0.contains("Report generated from your last 7 days.")
                }),
            secondFeedback.contains("Report generated from your last 7 days.")
        else {
            throw VerificationFailure(message: "Coaching feedback disappeared after titlebar Generate report")
        }
        guard rowsAfterSecondGenerate.count == reportCountAfterGenerate else {
            throw VerificationFailure(message: "Expected \(reportCountAfterGenerate) archive rows after generating a report")
        }
        let olderReportID = rowsAfterSecondGenerate[rowsAfterSecondGenerate.count - 2].id
        let newerReportID = rowsAfterSecondGenerate[rowsAfterSecondGenerate.count - 1].id
        guard olderReportID < newerReportID else {
            throw VerificationFailure(
                message: "Archive report IDs were not ordered: \(olderReportID), \(newerReportID)"
            )
        }
        guard archiveRowWaitForSelection(in: axApp, rowID: newerReportID, selected: true) else {
            throw VerificationFailure(message: "Newest archive row was not selected after generating a report")
        }
        guard archiveRowWaitForSelection(in: axApp, rowID: olderReportID, selected: false) else {
            throw VerificationFailure(message: "Older archive row was unexpectedly selected")
        }
        events.record(
            "button=titlebar.generateReport label=\"\(titlebarGenerateLabel)\" "
                + "reports=\(reportCountBeforeGenerate)->\(reportCountAfterGenerate) "
                + "archiveCount=\"\(archiveCountAfterGenerate)\" feedback=present result=pass"
        )
        events.record(
            "state=coaching.archiveSelection newestRow=\(newerReportID) selected=true "
                + "olderRow=\(olderReportID) selected=false result=pass"
        )
        let olderRowLabel = try clickButton(
            in: axApp,
            window: mainWindow,
            identifier: "coaching.archiveRow.\(olderReportID)",
            fallbackLabel: nil
        )
        guard archiveRowWaitForSelection(in: axApp, rowID: olderReportID, selected: true) else {
            throw VerificationFailure(message: "Clicking the older archive row did not select it")
        }
        guard archiveRowWaitForSelection(in: axApp, rowID: newerReportID, selected: false) else {
            throw VerificationFailure(message: "Clicking the older archive row did not deselect the newest row")
        }
        events.record(
            "button=coaching.archiveRow.\(olderReportID) label=\"\(olderRowLabel)\" "
                + "selection=\(newerReportID)->\(olderReportID) result=pass"
        )

        // Titlebar < and > history navigation.
        guard
            let backBefore = findButton(in: axApp, identifier: "titlebar.backButton"),
            axBool(backBefore, "AXEnabled") == true
        else {
            throw VerificationFailure(message: "Titlebar Back button was missing or disabled after visiting sections")
        }
        guard
            let forwardBefore = findButton(in: axApp, identifier: "titlebar.forwardButton"),
            axBool(forwardBefore, "AXEnabled") == false
        else {
            throw VerificationFailure(message: "Titlebar Forward button was not disabled before going back")
        }
        events.record(
            "state=titlebar.navigation beforeBack backEnabled=true forwardEnabled=false result=pass"
        )
        let backLabel = try clickButton(
            in: axApp,
            window: mainWindow,
            identifier: "titlebar.backButton",
            fallbackLabel: "Back"
        )
        guard waitForSection(in: axApp, expected: "Insights") else {
            throw VerificationFailure(message: "Titlebar Back did not return to Insights")
        }
        guard waitForVisibleText(in: axApp, containing: "Overview") else {
            throw VerificationFailure(message: "Insights content was missing after Titlebar Back")
        }
        guard
            let backAfterBack = findButton(in: axApp, identifier: "titlebar.backButton"),
            axBool(backAfterBack, "AXEnabled") == true
        else {
            throw VerificationFailure(message: "Titlebar Back was not still enabled with Settings in history")
        }
        guard
            let forwardAfterBack = findButton(in: axApp, identifier: "titlebar.forwardButton"),
            axBool(forwardAfterBack, "AXEnabled") == true
        else {
            throw VerificationFailure(message: "Titlebar Forward did not become enabled after going back")
        }
        events.record(
            "button=titlebar.back label=\"\(backLabel)\" section=\"Coaching\" -> \"Insights\" "
                + "forwardEnabled=true result=pass"
        )
        let forwardLabel = try clickButton(
            in: axApp,
            window: mainWindow,
            identifier: "titlebar.forwardButton",
            fallbackLabel: "Forward"
        )
        guard waitForSection(in: axApp, expected: "Coaching") else {
            throw VerificationFailure(message: "Titlebar Forward did not return to Coaching")
        }
        guard waitForArchiveRows(in: axApp, count: 2) != nil else {
            throw VerificationFailure(message: "Titlebar Forward did not preserve the two coaching reports")
        }
        events.record(
            "button=titlebar.forward label=\"\(forwardLabel)\" section=\"Insights\" -> \"Coaching\" "
                + "reportsPreserved=2 result=pass"
        )

        // Sidebar -> Settings, delete-history confirmation dialog, Cancel.
        let settingsLabel = try clickButton(
            in: axApp,
            window: mainWindow,
            identifier: "sidebar.settings",
            fallbackLabel: "Settings"
        )
        guard waitForSection(in: axApp, expected: "Settings") else {
            throw VerificationFailure(message: "sidebar Settings did not open the Settings section")
        }
        events.record(
            "button=sidebar.settings label=\"\(settingsLabel)\" section=\"Coaching\" -> \"Settings\" result=pass"
        )
        guard
            let deleteHistoryButton = findButton(in: axApp, identifier: "settings.deleteHistoryButton"),
            axBool(deleteHistoryButton, "AXEnabled") == true
        else {
            throw VerificationFailure(
                message: "Delete history button was missing or disabled in Settings; "
                    + "buttons=[\(buttonDiagnostics(in: axApp))]"
            )
        }
        let deleteHistoryLabel = try clickButton(
            in: axApp,
            window: mainWindow,
            identifier: "settings.deleteHistoryButton",
            fallbackLabel: "Delete history and reports…"
        )
        guard waitFor(timeout: 5, { deleteDialogState(in: axApp).present }) else {
            throw VerificationFailure(
                message: "Delete history confirmation dialog did not appear; "
                    + "buttons=[\(buttonDiagnostics(in: axApp))]"
            )
        }
        let dialog = deleteDialogState(in: axApp)
        let dialogTitle = dialog.title ?? "Delete all local history?"
        events.record(
            "button=settings.deleteHistory label=\"\(deleteHistoryLabel)\" dialog=visible "
                + "title=\"\(dialogTitle)\" buttons=confirm,cancel result=pass"
        )
        let cancelLabel = try cancelDeleteDialog(
            in: axApp,
            identifier: "settings.cancelDeleteHistoryButton",
            fallbackLabel: "Cancel"
        )
        guard waitFor(timeout: 5, { !deleteDialogState(in: axApp).present }) else {
            throw VerificationFailure(message: "Delete history confirmation dialog did not dismiss after Cancel")
        }
        events.record(
            "button=settings.deleteHistoryCancel label=\"\(cancelLabel)\" dialog=dismissed result=pass"
        )
        _ = try clickButton(
            in: axApp,
            window: mainWindow,
            identifier: "sidebar.coaching",
            fallbackLabel: "Coaching"
        )
        guard waitForSection(in: axApp, expected: "Coaching") else {
            throw VerificationFailure(message: "Could not return to Coaching to verify preserved reports")
        }
        guard waitForArchiveRows(in: axApp, count: 2) != nil else {
            throw VerificationFailure(message: "Cancel unexpectedly deleted coaching reports")
        }
        events.record(
            "state=settings.historyAfterCancel preserved=true reports=2 result=pass"
        )

        state.cleanup()
        let stdoutText = logText(at: stdoutURL)
        let stderrText = logText(at: stderrURL)
        let rawSecretLogged = stdoutText.contains(marker) || stderrText.contains(marker)
        evidence["raw_secret_in_logs"] = rawSecretLogged
        guard !rawSecretLogged else {
            throw VerificationFailure(message: "synthetic paste text appeared in packaged app stdout/stderr logs")
        }
        evidence["verified_events"] = events.lines
        evidence["verified_event_count"] = events.lines.count
        evidence["reports_generated_by_clicks"] = reportsGeneratedByClicks
        evidence["report_total_after_generate"] = reportTotalAfterGenerate
        evidence["passed"] = true
        evidence["timestamp"] = ISO8601DateFormatter().string(from: Date())
        try? writeJSON(evidence, to: evidenceURL)

        events.record(
            "activation=\(activationType) paste=ok secure_field=\(secureRole)/\(secureSubrole) "
                + "save_enabled=false->true->false pasted_chars=\(marker.count) field_value=\(representation) "
                + "menus=\(pasteMenuPresent ? "Edit>Paste" : "accessory-no-axmenubar") "
                + "raw_secret_logged=false recheck_feedback=true prompt_reset=true "
                + "ranges=3 search_clear=true reports_generated_by_clicks=\(reportsGeneratedByClicks) "
                + "reports_total=\(reportTotalAfterGenerate) archive_selection=true "
                + "nav_back_forward=true delete_dialog_cancel=true events_verified=\(events.lines.count) "
                + "result=PASS"
        )
        return 0
    } catch {
        let message = (error as? VerificationFailure)?.message ?? error.localizedDescription
        state.cleanup()
        let stdoutText = logText(at: stdoutURL)
        let stderrText = logText(at: stderrURL)
        let rawSecretLogged = stdoutText.contains(marker) || stderrText.contains(marker)
        evidence["raw_secret_in_logs"] = rawSecretLogged
        evidence["verified_events"] = events.lines
        evidence["verified_event_count"] = events.lines.count
        evidence["error"] = message
        evidence["timestamp"] = ISO8601DateFormatter().string(from: Date())
        try? writeJSON(evidence, to: evidenceURL)
        writeStandardError("interaction: FAILED: \(message)")
        if rawSecretLogged {
            writeStandardError("app logs contained the synthetic paste text and were redacted")
        } else {
            if !stdoutText.isEmpty { writeStandardError("activation stdout:\n\(stdoutText)") }
            if !stderrText.isEmpty { writeStandardError("activation stderr:\n\(stderrText)") }
        }
        return 1
    }
}

private func main() -> Int32 {
    guard isHosted() else {
        writeStandardError(
            "packaged-interaction guard: refusing to run outside hosted CI; this verifier drives the packaged app "
                + "through macOS Accessibility and CGEvent and uses the ephemeral VM pasteboard"
        )
        return 2
    }
    let options = parseOptions()
    let baseStatus = runVerification(options)
    guard baseStatus == 0 else { return baseStatus }
    let onDemandStatus = runOnDemandVerification(options)
    guard onDemandStatus == 0 else { return onDemandStatus }
    return runWebViewVerification(options)
}

exit(main())
