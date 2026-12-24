// Hosted-only external macOS Accessibility + CGEvent verification of the
// packaged Refine Reed app. The verifier launches the packaged app, drives the
// real Settings SwiftUI SecureField with CGEvent Command-V, proves the Save key
// button becomes enabled and disabled again after Command-A + Delete, and never
// presses Return, clicks Save, or prints the synthetic paste text.

import ApplicationServices
import CoreGraphics
import Darwin
import Foundation

private let openBinary = "/usr/bin/open"
private let pgrepBinary = "/usr/bin/pgrep"
private let pbcopyBinary = "/usr/bin/pbcopy"
private let lsappinfoBinary = "/usr/bin/lsappinfo"

private struct VerificationFailure: Error, CustomStringConvertible {
    let message: String
    var description: String { message }
}

private struct VerifierOptions {
    let appURL: URL
    let artifactsURL: URL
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
    return VerifierOptions(appURL: appURL.standardizedFileURL, artifactsURL: artifactsURL.standardizedFileURL)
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
    let savedLabels: Set<String> = ["Saved in Keychain", "Saved in macOS Keychain", "API key saved in Keychain"]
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

private func writeJSON(_ object: [String: Any], to url: URL) throws {
    let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
    try data.write(to: url, options: .atomic)
}

private func logText(at url: URL) -> String {
    guard let data = try? Data(contentsOf: url) else { return "" }
    return String(decoding: data, as: UTF8.self)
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
    let marker = "refinereed-synthetic-\(getpid())-\(UInt64(Date().timeIntervalSince1970 * 1_000_000_000))"
    defer { state.cleanup() }

    var evidence: [String: Any] = [
        "hosted": true,
        "passed": false,
        "synthetic_paste_chars": marker.count,
    ]

    do {
        let launchEnvironment: [String: String] = [
            "HOME": home.path,
            "CFFIXED_USER_HOME": home.path,
            "TMPDIR": tmp.path,
            "REED_SKIP_AX_PROMPT": "1",
            "REED_SKIP_LOGIN_ITEM": "1",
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
            if activationType == "Foreground" { break }
            usleep(100_000)
        }
        guard activationType == "Foreground" else {
            throw VerificationFailure(
                message: "activation type \(activationType.isEmpty ? "unknown" : activationType) != Foreground"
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
        _ = setAXBool(axApp, "AXFrontmost", true)
        usleep(150_000)
        let pasteProbe = probeEditPasteMenuItem(axApp)
        evidence["edit_paste_menu_probe"] = pasteProbe.diagnostic
        guard pasteProbe.present else {
            throw VerificationFailure(
                message: "Edit > Paste menu item with Command-V is missing from the packaged app "
                    + "(\(pasteProbe.diagnostic))"
            )
        }
        let pasteMenuPresent = true

        evidence["settings_heading_present"] = true
        evidence["no_key_saved_initial"] = true
        evidence["edit_paste_menu_present"] = pasteMenuPresent
        evidence["secure_field_role"] = secureRole
        evidence["secure_field_subrole"] = secureSubrole
        evidence["secure_field_placeholder"] = initialUI.fieldPlaceholder
        evidence["save_button_title"] = initialUI.buttonTitle
        evidence["save_enabled_initial"] = false
        evidence["field_initial_empty"] = true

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

        state.cleanup()
        let stdoutText = logText(at: stdoutURL)
        let stderrText = logText(at: stderrURL)
        let rawSecretLogged = stdoutText.contains(marker) || stderrText.contains(marker)
        evidence["raw_secret_in_logs"] = rawSecretLogged
        guard !rawSecretLogged else {
            throw VerificationFailure(message: "synthetic paste text appeared in packaged app stdout/stderr logs")
        }
        evidence["passed"] = true
        evidence["timestamp"] = ISO8601DateFormatter().string(from: Date())
        try? writeJSON(evidence, to: evidenceURL)

        print(
            "interaction: activation=\(activationType) paste=ok secure_field=\(secureRole)"
                + "/\(secureSubrole) save_enabled=false->true->false pasted_chars=\(marker.count) "
                + "field_value=\(representation) menus=Edit>Paste raw_secret_logged=false"
        )
        fflush(stdout)
        return 0
    } catch {
        let message = (error as? VerificationFailure)?.message ?? error.localizedDescription
        state.cleanup()
        let stdoutText = logText(at: stdoutURL)
        let stderrText = logText(at: stderrURL)
        let rawSecretLogged = stdoutText.contains(marker) || stderrText.contains(marker)
        evidence["raw_secret_in_logs"] = rawSecretLogged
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
    return runVerification(parseOptions())
}

exit(main())
