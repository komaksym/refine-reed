// Hosted-only end-to-end verification of packaged Refine Reed against a real
// Electron + Lexical composer (no WKWebView mock). Measures whether AX reads
// the composer without forced accessibility flags, whether one Tab acceptance
// applies every edit across multi-sentence / multi-paragraph text while
// preserving blank lines, links, query strings, and inline pills, and whether
// the user's clipboard sentinel is restored.

import AppKit
import ApplicationServices
import Carbon
import CoreGraphics
import Darwin
import Foundation

private let clipboardSentinel = "REED_CLIPBOARD_SENTINEL"
private let expectedURL = "https://example.com/search?q=lexical+ax&lang=en&page=2"
private let expectedPillLabel = "t3-pstack:correct"

private struct VerificationFailure: Error, CustomStringConvertible {
    let message: String
    var description: String { message }
}

private struct Options {
    let appURL: URL
    let artifactsURL: URL
    let repoRoot: URL
    let fixtureDir: URL
    let mode: String
}

private struct ScenarioSpec {
    let name: String
    let fixtureScenario: String
    let selectMode: String
    let pressSelectAllShortcut: Bool
    let expectedBeforeParagraphs: [String]
    let expectedAfterParagraphs: [String]
    let expectAllParagraphsInRequest: Bool
    let expectedLinkURL: String?
    let expectedPillLabel: String?
}

private let scenarios: [ScenarioSpec] = [
    ScenarioSpec(
        name: "plain_multi_paragraph_select_all",
        fixtureScenario: "plain_multi_paragraph",
        selectMode: "end",
        pressSelectAllShortcut: true,
        expectedBeforeParagraphs: [
            "First pargraph has a tpyo. Second sentnce also needs fixing.",
            "",
            "See \(expectedURL) for mor details.",
            "",
            "Third pargraph ends with anothr error.",
        ],
        expectedAfterParagraphs: [
            "First paragraph has a typo. Second sentence also needs fixing.",
            "",
            "See \(expectedURL) for more details.",
            "",
            "Third paragraph ends with another error.",
        ],
        expectAllParagraphsInRequest: true,
        expectedLinkURL: nil,
        expectedPillLabel: nil
    ),
    ScenarioSpec(
        name: "link_multi_paragraph_select_all",
        fixtureScenario: "link_multi_paragraph",
        selectMode: "end",
        pressSelectAllShortcut: true,
        expectedBeforeParagraphs: [
            "First pargraph has a tpyo. Second sentnce also needs fixing.",
            "",
            "Check the docs at \(expectedURL) for mor details.",
            "",
            "Third pargraph ends with anothr error.",
        ],
        expectedAfterParagraphs: [
            "First paragraph has a typo. Second sentence also needs fixing.",
            "",
            "Check the docs at \(expectedURL) for more details.",
            "",
            "Third paragraph ends with another error.",
        ],
        expectAllParagraphsInRequest: true,
        expectedLinkURL: expectedURL,
        expectedPillLabel: nil
    ),
    ScenarioSpec(
        name: "plain_multi_paragraph_caret",
        fixtureScenario: "plain_multi_paragraph",
        selectMode: "end",
        pressSelectAllShortcut: false,
        expectedBeforeParagraphs: [
            "First pargraph has a tpyo. Second sentnce also needs fixing.",
            "",
            "See \(expectedURL) for mor details.",
            "",
            "Third pargraph ends with anothr error.",
        ],
        expectedAfterParagraphs: [
            "First paragraph has a typo. Second sentence also needs fixing.",
            "",
            "See \(expectedURL) for more details.",
            "",
            "Third paragraph ends with another error.",
        ],
        expectAllParagraphsInRequest: true,
        expectedLinkURL: nil,
        expectedPillLabel: nil
    ),
    ScenarioSpec(
        name: "pill",
        fixtureScenario: "pill",
        selectMode: "end",
        pressSelectAllShortcut: false,
        expectedBeforeParagraphs: [
            "\(expectedPillLabel) Please fix teh typo in the composer."
        ],
        expectedAfterParagraphs: [
            "\(expectedPillLabel) Please fix the typo in the composer."
        ],
        expectAllParagraphsInRequest: true,
        expectedLinkURL: nil,
        expectedPillLabel: expectedPillLabel
    ),
]

private func writeStderr(_ message: String) {
    FileHandle.standardError.write(Data((message + "\n").utf8))
}

private func isHosted() -> Bool {
    let env = ProcessInfo.processInfo.environment
    return env["GITHUB_ACTIONS"] == "true" && env["RUNNER_ENVIRONMENT"] == "github-hosted"
}

private func parseOptions() -> Options {
    let fallbackRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
    var repoRoot = fallbackRoot
    var appPath: String?
    var artifactsPath: String?
    var fixturePath: String?
    var mode = "auto"
    let args = Array(CommandLine.arguments)
    var i = 1
    while i < args.count {
        let arg = args[i]
        switch arg {
        case "--repo-root":
            if i + 1 < args.count { repoRoot = URL(fileURLWithPath: args[i + 1]); i += 1 }
        case "--app":
            if i + 1 < args.count { appPath = args[i + 1]; i += 1 }
        case "--artifacts":
            if i + 1 < args.count { artifactsPath = args[i + 1]; i += 1 }
        case "--fixture":
            if i + 1 < args.count { fixturePath = args[i + 1]; i += 1 }
        case "--mode":
            if i + 1 < args.count { mode = args[i + 1]; i += 1 }
        default:
            break
        }
        i += 1
    }
    let appURL = appPath.map { URL(fileURLWithPath: $0) }
        ?? repoRoot.appendingPathComponent("dist/Refine Reed.app")
    let artifactsURL = artifactsPath.map { URL(fileURLWithPath: $0) }
        ?? repoRoot.appendingPathComponent("artifacts/electron-lexical")
    let fixtureDir = fixturePath.map { URL(fileURLWithPath: $0) }
        ?? repoRoot.appendingPathComponent("scripts/fixtures/ElectronLexicalEditor")
    return Options(
        appURL: appURL.standardizedFileURL,
        artifactsURL: artifactsURL.standardizedFileURL,
        repoRoot: repoRoot.standardizedFileURL,
        fixtureDir: fixtureDir.standardizedFileURL,
        mode: mode
    )
}

private func escapeForLog(_ text: String) -> String {
    text
        .replacingOccurrences(of: "\\", with: "\\\\")
        .replacingOccurrences(of: "\n", with: "\\n")
        .replacingOccurrences(of: "\r", with: "\\r")
        .replacingOccurrences(of: "\t", with: "\\t")
        .replacingOccurrences(of: "\u{FFFC}", with: "\\u{FFFC}")
}

private func writeJSON(_ object: [String: Any], to url: URL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
    try data.write(to: url, options: .atomic)
}

private func readJSONFile(at url: URL) -> [String: Any]? {
    guard let data = try? Data(contentsOf: url) else { return nil }
    return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
}

private func logText(at url: URL) -> String {
    guard let data = try? Data(contentsOf: url) else { return "" }
    return String(decoding: data, as: UTF8.self)
}

private func waitFor(timeout: TimeInterval = 5.0, poll: useconds_t = 50_000, _ predicate: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while true {
        if predicate() { return true }
        if Date() >= deadline { return false }
        usleep(poll)
    }
}

private func waitForJSONFile(at url: URL, timeout: TimeInterval = 15.0) -> [String: Any]? {
    let deadline = Date().addingTimeInterval(timeout)
    while true {
        if let json = readJSONFile(at: url) { return json }
        if Date() >= deadline { return nil }
        usleep(100_000)
    }
}

private func stopProcess(_ process: Process?) {
    guard let process else { return }
    if process.isRunning { process.terminate() }
    let deadline = Date().addingTimeInterval(2.5)
    while process.isRunning && Date() < deadline { usleep(25_000) }
    if process.isRunning { kill(process.processIdentifier, SIGKILL) }
    process.waitUntilExit()
}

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

// MARK: - Loopback HTTP helpers

private func httpJSON(
    port: Int,
    method: String,
    path: String,
    body: [String: Any]? = nil,
    timeout: TimeInterval = 5.0
) throws -> [String: Any] {
    guard let url = URL(string: "http://127.0.0.1:\(port)\(path)") else {
        throw VerificationFailure(message: "invalid loopback URL for port \(port)\(path)")
    }
    var request = URLRequest(url: url, timeoutInterval: timeout)
    request.httpMethod = method
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    if let body {
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
    }
    let semaphore = DispatchSemaphore(value: 0)
    var outData: Data?
    var outError: Error?
    var outResponse: URLResponse?
    let task = URLSession(configuration: .ephemeral).dataTask(with: request) { data, response, error in
        outData = data
        outResponse = response
        outError = error
        semaphore.signal()
    }
    task.resume()
    if semaphore.wait(timeout: .now() + timeout + 1.0) == .timedOut {
        task.cancel()
        throw VerificationFailure(message: "HTTP \(method) \(path) timed out")
    }
    if let outError { throw outError }
    let status = (outResponse as? HTTPURLResponse)?.statusCode ?? 0
    guard status == 200, let outData,
        let json = (try? JSONSerialization.jsonObject(with: outData)) as? [String: Any]
    else {
        throw VerificationFailure(
            message: "HTTP \(method) \(path) returned status \(status) body=\(String(decoding: outData ?? Data(), as: UTF8.self))"
        )
    }
    return json
}

// MARK: - Mock OpenRouter loopback server

private final class MockOpenRouter {
    let port: UInt16
    private let listenFD: Int32
    private let queue = DispatchQueue(label: "ElectronLexical.mock-openrouter")
    private let lock = NSLock()
    private var stopped = false
    private var recordedUserTexts: [String] = []
    private var recordedOriginalTexts: [String] = []
    private var responsesSent = 0

    init() throws {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw VerificationFailure(message: "mock socket failed: \(errno)") }
        var reuse: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let boundOK = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard boundOK == 0 else {
            let code = errno; close(fd)
            throw VerificationFailure(message: "mock bind failed: \(code)")
        }
        guard listen(fd, 8) == 0 else {
            let code = errno; close(fd)
            throw VerificationFailure(message: "mock listen failed: \(code)")
        }
        var bound = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameOK = withUnsafeMutablePointer(to: &bound) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(fd, $0, &length)
            }
        }
        guard nameOK == 0 else {
            let code = errno; close(fd)
            throw VerificationFailure(message: "mock getsockname failed: \(code)")
        }
        listenFD = fd
        port = UInt16(bigEndian: bound.sin_port)
        queue.async { [weak self] in self?.acceptLoop() }
    }

    deinit { stop() }

    var endpointURLString: String { "http://127.0.0.1:\(port)/api/v1/chat/completions" }

    func reset() {
        lock.lock()
        recordedUserTexts = []
        recordedOriginalTexts = []
        responsesSent = 0
        lock.unlock()
    }

    var requests: [String] {
        lock.lock(); defer { lock.unlock() }
        return recordedUserTexts
    }

    var originalTexts: [String] {
        lock.lock(); defer { lock.unlock() }
        return recordedOriginalTexts
    }

    var requestCount: Int { requests.count }

    func stop() {
        lock.lock()
        let already = stopped
        stopped = true
        lock.unlock()
        guard !already else { return }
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
        let sep = Data("\r\n\r\n".utf8)
        var data = Data()
        var buf = [UInt8](repeating: 0, count: 8192)
        var headerRange: Range<Data.Index>?
        var contentLength = 0
        while headerRange == nil {
            let n = buf.withUnsafeMutableBytes { read(client, $0.baseAddress, $0.count) }
            if n <= 0 { return }
            data.append(contentsOf: buf[0..<n])
            if data.count > 1_048_576 { return }
            if let r = data.range(of: sep) {
                headerRange = r
                let head = String(decoding: data[..<r.lowerBound], as: UTF8.self)
                for line in head.components(separatedBy: "\r\n").dropFirst() {
                    let parts = line.split(separator: ":", maxSplits: 1)
                    if parts.count == 2 && parts[0].trimmingCharacters(in: .whitespaces).lowercased() == "content-length" {
                        contentLength = Int(parts[1].trimmingCharacters(in: .whitespaces)) ?? 0
                    }
                }
            }
        }
        guard let headerRange else { return }
        let start = headerRange.upperBound
        while data.count < start + contentLength {
            let n = buf.withUnsafeMutableBytes { read(client, $0.baseAddress, $0.count) }
            if n <= 0 { return }
            data.append(contentsOf: buf[0..<n])
            if data.count > 1_048_576 { return }
        }
        let body = data.subdata(in: start..<min(data.count, start + contentLength))
        let userText = Self.extractUserText(from: body)
        let original = Self.extractOriginalText(from: userText)
        lock.lock()
        recordedUserTexts.append(userText)
        recordedOriginalTexts.append(original)
        lock.unlock()

        let corrected = Self.applyFixtureCorrections(to: original)
        let explanation = corrected == original ? "No changes." : "Fixed spelling typos while preserving formatting and links."
        let content = Self.suggestionJSON(corrected, explanation, "spelling")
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
                let w = write(client, base + offset, raw.count - offset)
                if w <= 0 { break }
                offset += w
            }
        }
    }

    private static func applyFixtureCorrections(to input: String) -> String {
        var text = input
        let replacements: [(String, String)] = [
            ("First pargraph has a tpyo.", "First paragraph has a typo."),
            ("Second sentnce also needs fixing.", "Second sentence also needs fixing."),
            ("for mor details.", "for more details."),
            ("Third pargraph ends with anothr error.", "Third paragraph ends with another error."),
            ("Please fix teh typo in the composer.", "Please fix the typo in the composer."),
        ]
        for (old, new) in replacements {
            text = text.replacingOccurrences(of: old, with: new)
        }
        return text
    }

    private static func extractUserText(from body: Data) -> String {
        guard let raw = try? JSONSerialization.jsonObject(with: body),
            let obj = raw as? [String: Any],
            let messages = obj["messages"] as? [[String: Any]],
            let last = messages.last,
            let content = last["content"] as? String
        else { return "" }
        return content
    }

    private static func extractOriginalText(from userText: String) -> String {
        // PromptBuilder.userMessage puts "<instruction>:\n\n<original>".
        guard let range = userText.range(of: "\n\n") else { return userText }
        return String(userText[range.upperBound...])
    }

    private static func suggestionJSON(_ suggestion: String, _ explanation: String, _ category: String) -> String {
        let obj: [String: String] = [
            "suggestion": suggestion,
            "explanation": explanation,
            "category": category,
        ]
        let data = (try? JSONSerialization.data(withJSONObject: obj)) ?? Data("{}".utf8)
        return String(data: data, encoding: .utf8) ?? "{}"
    }

    private static func chatCompletion(content: String) -> Data {
        let obj: [String: Any] = [
            "id": "chatcmpl-electron-lexical",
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
        return (try? JSONSerialization.data(withJSONObject: obj)) ?? Data()
    }
}

// MARK: - AX helpers

private func copyAX(_ element: AXUIElement, _ attr: String) -> (AXError, CFTypeRef?) {
    var value: CFTypeRef?
    let err = AXUIElementCopyAttributeValue(element, attr as CFString, &value)
    return (err, value)
}

private func axString(_ element: AXUIElement, _ attr: String) -> String? {
    let (err, value) = copyAX(element, attr)
    guard err == .success, let value else { return nil }
    if let s = value as? String { return s }
    if let a = value as? NSAttributedString { return a.string }
    return nil
}

private func axBool(_ element: AXUIElement, _ attr: String) -> Bool? {
    let (err, value) = copyAX(element, attr)
    guard err == .success, let value, CFGetTypeID(value) == CFBooleanGetTypeID() else { return nil }
    return CFBooleanGetValue(unsafeBitCast(value, to: CFBoolean.self))
}

private func axInt(_ element: AXUIElement, _ attr: String) -> Int? {
    let (err, value) = copyAX(element, attr)
    guard err == .success, let value else { return nil }
    return (value as? NSNumber)?.intValue
}

private func axRange(_ element: AXUIElement, _ attr: String) -> NSRange? {
    let (err, value) = copyAX(element, attr)
    guard err == .success, let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
    var cf = CFRange()
    guard AXValueGetValue(unsafeBitCast(value, to: AXValue.self), .cfRange, &cf) else { return nil }
    return NSRange(location: cf.location, length: cf.length)
}

private func axChildren(_ element: AXUIElement) -> [AXUIElement] {
    let (err, value) = copyAX(element, "AXChildren")
    guard err == .success, let value, CFGetTypeID(value) == CFArrayGetTypeID() else { return [] }
    let arr = unsafeBitCast(value, to: CFArray.self)
    var result: [AXUIElement] = []
    for i in 0..<CFArrayGetCount(arr) {
        guard let raw = CFArrayGetValueAtIndex(arr, i) else { continue }
        let el = Unmanaged<AXUIElement>.fromOpaque(raw).takeUnretainedValue()
        if CFGetTypeID(el) == AXUIElementGetTypeID() { result.append(el) }
    }
    return result
}

private func probeElectronMenus(pid: pid_t) -> [String: Any] {
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 1.0)
    let (mbErr, mbVal) = copyAX(app, kAXMenuBarAttribute as String)
    guard mbErr == .success, let mbVal, CFGetTypeID(mbVal) == AXUIElementGetTypeID() else {
        return ["menu_bar_error": Int(mbErr.rawValue), "edit_found": false]
    }
    let menuBar = unsafeBitCast(mbVal, to: AXUIElement.self)
    var topTitles: [String] = []
    var editItems: [[String: Any]] = []
    var editFound = false
    for top in axChildren(menuBar) {
        let title = axString(top, kAXTitleAttribute as String) ?? ""
        topTitles.append(title)
        if title.caseInsensitiveCompare("Edit") == .orderedSame {
            editFound = true
            for sub in axChildren(top) where axString(sub, kAXRoleAttribute as String) == (kAXMenuRole as String) {
                for item in axChildren(sub) {
                    editItems.append([
                        "title": axString(item, kAXTitleAttribute as String) ?? "",
                        "role": axString(item, kAXRoleAttribute as String) ?? "",
                        "enabled": axBool(item, kAXEnabledAttribute as String) ?? NSNull(),
                        "cmd_char": axString(item, kAXMenuItemCmdCharAttribute as String) ?? "",
                        "cmd_modifiers": axInt(item, kAXMenuItemCmdModifiersAttribute as String) ?? NSNull(),
                    ])
                }
            }
        }
    }
    return [
        "menu_bar_error": 0,
        "top_titles": topTitles,
        "edit_found": editFound,
        "edit_items": editItems,
    ]
}

private func probeAXFocus(pid: pid_t) -> [String: Any] {
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 1.0)
    let (manualErr, manualVal) = copyAX(app, "AXManualAccessibility")
    let (enhErr, enhVal) = copyAX(app, "AXEnhancedUserInterface")
    let (err, focusedRaw) = copyAX(app, kAXFocusedUIElementAttribute as String)
    var out: [String: Any] = [
        "focused_error": Int(err.rawValue),
        "manual_ax_read_error": Int(manualErr.rawValue),
        "manual_ax_value": manualVal.map { String(describing: $0) } ?? NSNull(),
        "enhanced_ui_read_error": Int(enhErr.rawValue),
        "enhanced_ui_value": enhVal.map { String(describing: $0) } ?? NSNull(),
    ]
    guard err == .success, let focusedRaw, CFGetTypeID(focusedRaw) == AXUIElementGetTypeID() else {
        out["focused_present"] = false
        return out
    }
    let focused = unsafeBitCast(focusedRaw, to: AXUIElement.self)
    out["focused_present"] = true
    out["role"] = axString(focused, kAXRoleAttribute as String) ?? ""
    out["subrole"] = axString(focused, kAXSubroleAttribute as String) ?? ""
    out["title"] = axString(focused, kAXTitleAttribute as String) ?? ""
    out["description"] = axString(focused, kAXDescriptionAttribute as String) ?? ""
    let (valErr, _) = copyAX(focused, kAXValueAttribute as String)
    out["value_error"] = Int(valErr.rawValue)
    out["value"] = axString(focused, kAXValueAttribute as String) ?? ""
    out["selected_text"] = axString(focused, kAXSelectedTextAttribute as String) ?? ""
    if let range = axRange(focused, kAXSelectedTextRangeAttribute as String) {
        out["selected_range"] = [range.location, range.length]
    }
    return out
}

private func waitForMainWindow(pid: pid_t, timeout: TimeInterval = 10.0) -> Bool {
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 0.5)
    return waitFor(timeout: timeout) {
        let (err, val) = copyAX(app, kAXWindowsAttribute as String)
        guard err == .success, let val, CFGetTypeID(val) == CFArrayGetTypeID() else { return false }
        return CFArrayGetCount(unsafeBitCast(val, to: CFArray.self)) > 0
    }
}

private func cardWindowCount(pid: pid_t) -> Int {
    guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        as? [[String: Any]]
    else { return 0 }
    return list.filter { info in
        let owner = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value ?? 0
        let layer = (info[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0
        return owner == pid && layer == 3
    }.count
}

private func ensureFrontmost(pid: pid_t, port: Int, timeout: TimeInterval = 6.0) -> Bool {
    return waitFor(timeout: timeout, poll: 150_000) {
        _ = try? httpJSON(port: port, method: "POST", path: "/activate", body: [:])
        return NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
    }
}

// MARK: - Running one mode

private struct ModeResult {
    let mode: String
    let results: [[String: Any]]
    let menuProbe: [String: Any]
    let readyInfo: [String: Any]
    let allPassed: Bool
    let anyAXPreconditionFailed: Bool
}

private func runMode(
    mode: String,
    options: Options
) -> ModeResult {
    let fm = FileManager.default
    let modeDir = options.artifactsURL.appendingPathComponent(mode)
    let home = modeDir.appendingPathComponent("home")
    let tmp = modeDir.appendingPathComponent("tmp")
    let readyURL = modeDir.appendingPathComponent("electron-ready.json")
    let electronLog = modeDir.appendingPathComponent("electron.log")
    let appStdout = modeDir.appendingPathComponent("app.stdout.log")
    let appStderr = modeDir.appendingPathComponent("app.stderr.log")
    let stateFile = modeDir.appendingPathComponent("app-state.json")

    var server: MockOpenRouter?
    var electronProc: Process?
    var electronLogHandle: FileHandle?
    var appProc: Process?
    var appStdoutHandle: FileHandle?
    var appStderrHandle: FileHandle?

    defer {
        stopProcess(electronProc)
        try? electronLogHandle?.close()
        stopProcess(appProc)
        try? appStdoutHandle?.close()
        try? appStderrHandle?.close()
        server?.stop()
    }

    var scenarioResults: [[String: Any]] = []
    var menuProbe: [String: Any] = [:]
    var readyInfo: [String: Any] = [:]
    var anyAXFailed = false

    do {
        if fm.fileExists(atPath: modeDir.path) { try fm.removeItem(at: modeDir) }
        try fm.createDirectory(at: home, withIntermediateDirectories: true)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        _ = setClipboardSentinel()

        let mock = try MockOpenRouter()
        server = mock

        let electronBin = options.fixtureDir.appendingPathComponent("node_modules/.bin/electron")
        guard fm.isExecutableFile(atPath: electronBin.path) else {
            throw VerificationFailure(message: "electron binary missing at \(electronBin.path)")
        }
        guard fm.fileExists(atPath: options.fixtureDir.appendingPathComponent("dist/renderer.js").path) else {
            throw VerificationFailure(message: "built dist/renderer.js missing under \(options.fixtureDir.path)")
        }

        guard fm.createFile(atPath: electronLog.path, contents: nil),
            fm.createFile(atPath: appStdout.path, contents: nil),
            fm.createFile(atPath: appStderr.path, contents: nil)
        else {
            throw VerificationFailure(message: "could not create log files under \(modeDir.path)")
        }
        electronLogHandle = try FileHandle(forWritingTo: electronLog)
        appStdoutHandle = try FileHandle(forWritingTo: appStdout)
        appStderrHandle = try FileHandle(forWritingTo: appStderr)

        var electronArgs = [options.fixtureDir.path, "--ready-file", readyURL.path]
        if mode == "forced-electron" { electronArgs.append("--force-ax-electron") }
        if mode == "forced-renderer" { electronArgs.append("--force-ax-renderer") }

        let electron = Process()
        electron.executableURL = electronBin
        electron.arguments = electronArgs
        electron.currentDirectoryURL = options.fixtureDir
        electron.standardOutput = electronLogHandle
        electron.standardError = electronLogHandle
        try electron.run()
        electronProc = electron
        let electronPID = electron.processIdentifier

        guard let ready = waitForJSONFile(at: readyURL, timeout: 20.0),
            let editorPort = ready["bind_port"] as? Int,
            (1...65_535).contains(editorPort)
        else {
            throw VerificationFailure(
                message: "Electron fixture did not become ready (mode=\(mode)): log=\(logText(at: electronLog).suffix(1000))"
            )
        }
        readyInfo = ready
        let readyPID = (ready["pid"] as? Int).map { Int32($0) } ?? electronPID

        var appEnv = ProcessInfo.processInfo.environment
        appEnv.removeValue(forKey: "REED_FORCE_UNTRUSTED_FOR_TEST")
        let overrides: [String: String] = [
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
        for (k, v) in overrides { appEnv[k] = v }

        let app = Process()
        app.executableURL = options.appURL.appendingPathComponent("Contents/MacOS/RefineReed")
        app.environment = appEnv
        app.standardOutput = appStdoutHandle
        app.standardError = appStderrHandle
        try app.run()
        appProc = app
        let appPID = app.processIdentifier

        guard waitForMainWindow(pid: appPID, timeout: 10.0) else {
            throw VerificationFailure(
                message: "Refine Reed main window did not appear: stderr=\(logText(at: appStderr).suffix(500))"
            )
        }

        let frontOK = ensureFrontmost(pid: readyPID, port: editorPort, timeout: 8.0)
        usleep(400_000)
        menuProbe = probeElectronMenus(pid: readyPID)
        print("electron-lexical[\(mode)]: ready pid=\(readyPID) frontmost=\(frontOK) electron=\(ready["electron_version"] ?? "?") chrome=\(ready["chrome_version"] ?? "?") ax_support=\(ready["accessibility_support_enabled"] ?? "?") menu_edit=\(menuProbe["edit_found"] ?? false)")
        fflush(stdout)

        for spec in scenarios {
            // Dismiss any leftover card from a previous scenario.
            if let st = readJSONFile(at: stateFile), (st["phase"] as? String) != "idle" {
                postKey(CGKeyCode(kVK_Escape), flags: [])
                _ = waitFor(timeout: 1.5) {
                    (readJSONFile(at: stateFile)?["phase"] as? String) == "idle"
                }
            }
            mock.reset()
            let sentinelCountBefore = setClipboardSentinel()
            let frontBefore = ensureFrontmost(pid: readyPID, port: editorPort, timeout: 4.0)

            var record: [String: Any] = [
                "mode": mode,
                "scenario": spec.name,
                "verdict": "NOT_MEASURED",
                "frontmost": frontBefore,
                "clipboard_before": clipboardSentinel,
                "clipboard_change_count_before": sentinelCountBefore,
            ]

            let loaded = try httpJSON(
                port: editorPort,
                method: "POST",
                path: "/scenario",
                body: ["name": spec.fixtureScenario, "select": spec.selectMode]
            )
            usleep(350_000)
            let beforeState = try httpJSON(port: editorPort, method: "GET", path: "/state")
            let beforeFields = beforeState["fields"] as? [String: Any] ?? [:]
            let beforeFieldA = beforeFields["a"] as? [String: Any] ?? [:]
            let beforeLexicalText = beforeFieldA["text"] as? String ?? ""
            let beforeParagraphs = beforeState["paragraphs"] as? [String] ?? []
            let beforeLinks = beforeState["links"] as? [[String: Any]] ?? []
            let beforePills = beforeState["pills"] as? [[String: Any]] ?? []
            record["before_lexical_text"] = beforeLexicalText
            record["before_dom_inner_text"] = beforeState["dom_inner_text"] as? String ?? ""
            record["before_paragraphs"] = beforeParagraphs
            record["before_links"] = beforeLinks
            record["before_pills"] = beforePills
            record["before_lexical_json"] = beforeState["lexical_json"] ?? NSNull()
            record["before_selection"] = beforeFieldA["selection"] ?? []
            record["before_electron_ax_support"] = beforeState["accessibility_support_enabled"] ?? NSNull()
            _ = loaded

            guard beforeParagraphs == spec.expectedBeforeParagraphs else {
                record["verdict"] = "NOT_MEASURED"
                record["reason"] = "Lexical precondition failed: beforeParagraphs=\(beforeParagraphs) expected=\(spec.expectedBeforeParagraphs)"
                scenarioResults.append(record)
                print("electron-lexical[\(mode)][\(spec.name)]: NOT_MEASURED reason=\"\(record["reason"] ?? "")\"")
                continue
            }

            if let expectedLink = spec.expectedLinkURL {
                let hasLink = beforeLinks.contains { ($0["url"] as? String) == expectedLink }
                guard hasLink else {
                    record["verdict"] = "NOT_MEASURED"
                    record["reason"] = "Lexical precondition failed: missing link \(expectedLink) in \(beforeLinks)"
                    scenarioResults.append(record)
                    print("electron-lexical[\(mode)][\(spec.name)]: NOT_MEASURED reason=\"\(record["reason"] ?? "")\"")
                    continue
                }
            }
            if let expectedPill = spec.expectedPillLabel {
                let hasPill = beforePills.contains { ($0["label"] as? String) == expectedPill }
                guard hasPill else {
                    record["verdict"] = "NOT_MEASURED"
                    record["reason"] = "Lexical precondition failed: missing pill \(expectedPill) in \(beforePills)"
                    scenarioResults.append(record)
                    print("electron-lexical[\(mode)][\(spec.name)]: NOT_MEASURED reason=\"\(record["reason"] ?? "")\"")
                    continue
                }
            }

            // AX precondition check: poll briefly for Chromium to populate AX focus/value.
            var axProbe: [String: Any] = [:]
            let axReady = waitFor(timeout: 2.5, poll: 150_000) {
                axProbe = probeAXFocus(pid: readyPID)
                let present = (axProbe["focused_present"] as? Bool) == true
                let role = axProbe["role"] as? String ?? ""
                let value = axProbe["value"] as? String ?? ""
                return present
                    && ["AXTextArea", "AXTextField", "AXComboBox"].contains(role)
                    && !value.isEmpty
            }
            record["before_ax"] = axProbe
            let beforeAXRole = axProbe["role"] as? String ?? ""
            let beforeAXValue = axProbe["value"] as? String ?? ""
            let axNormalized = beforeAXValue.replacingOccurrences(of: "\r\n", with: "\n")
            let textMatchesAX = axNormalized == beforeLexicalText
            record["before_ax_matches_lexical_exact"] = textMatchesAX

            guard axReady else {
                anyAXFailed = true
                record["verdict"] = "NOT_MEASURED"
                record["reason"] = "AX precondition failed: focused_present=\(axProbe["focused_present"] ?? false) focused_error=\(axProbe["focused_error"] ?? "?") role=\"\(beforeAXRole)\" value=\"\(escapeForLog(beforeAXValue))\""
                scenarioResults.append(record)
                print("electron-lexical[\(mode)][\(spec.name)]: NOT_MEASURED reason=\"\(record["reason"] ?? "")\"")
                continue
            }

            if !textMatchesAX {
                // Record loudly! We still run the scenario OR mark exact mismatch depending on whether all text is present.
                let axNonEmptyMatch = beforeParagraphs.allSatisfy { p in p.isEmpty || beforeAXValue.contains(p) }
                record["before_ax_contains_all_paragraphs"] = axNonEmptyMatch
                print("electron-lexical[\(mode)][\(spec.name)]: NOTE AX value differs from Lexical exact text: ax=\"\(escapeForLog(beforeAXValue))\" lexical=\"\(escapeForLog(beforeLexicalText))\"")
                if !axNonEmptyMatch {
                    anyAXFailed = true
                    record["verdict"] = "NOT_MEASURED"
                    record["reason"] = "AX value mismatch: ax=\"\(escapeForLog(beforeAXValue))\" lexical=\"\(escapeForLog(beforeLexicalText))\""
                    scenarioResults.append(record)
                    print("electron-lexical[\(mode)][\(spec.name)]: NOT_MEASURED reason=\"\(record["reason"] ?? "")\"")
                    continue
                }
            }

            if spec.pressSelectAllShortcut {
                postKey(0x00, flags: .maskCommand)
                usleep(250_000)
                let afterSelAX = probeAXFocus(pid: readyPID)
                let afterSelState = try httpJSON(port: editorPort, method: "GET", path: "/state")
                record["after_cmd_a_ax_range"] = afterSelAX["selected_range"] ?? []
                record["after_cmd_a_lexical_selection"] = ((afterSelState["fields"] as? [String: Any])?["a"] as? [String: Any])?["selection"] ?? []
            }

            if spec.name == "plain_multi_paragraph_caret" {
                let lexicalSelection = (beforeFieldA["selection"] as? [NSNumber])?.map(\.intValue) ?? []
                let axSelection = (axProbe["selected_range"] as? [NSNumber])?.map(\.intValue) ?? []
                guard lexicalSelection.count == 2, lexicalSelection[1] == 0,
                    axSelection.count == 2, axSelection[1] == 0
                else {
                    record["verdict"] = "FAIL"
                    record["reason"] = "Expected collapsed caret selection (length 0) before hotkey: lexical=\(lexicalSelection) ax=\(axSelection)"
                    scenarioResults.append(record)
                    print("electron-lexical[\(mode)][\(spec.name)]: FAIL reason=\"\(record["reason"] ?? "")\"")
                    fflush(stdout)
                    continue
                }
            }

            // Trigger Refine Reed on-demand check.
            postKey(CGKeyCode(kVK_Space), flags: [.maskControl, .maskShift])
            let gotRequest = waitFor(timeout: 3.0) { mock.requestCount >= 1 }
            guard gotRequest else {
                let appState = readJSONFile(at: stateFile) ?? [:]
                record["verdict"] = "FAIL"
                record["reason"] = "Control+Shift+Space produced 0 mock requests (app_state=\(appState))"
                record["app_state"] = appState
                scenarioResults.append(record)
                print("electron-lexical[\(mode)][\(spec.name)]: FAIL reason=\"\(record["reason"] ?? "")\"")
                continue
            }
            let sentOriginal = mock.originalTexts.first ?? ""
            record["mock_request_count_before_tab"] = mock.requestCount
            record["mock_request_original_text"] = sentOriginal

            let suggesting = waitFor(timeout: 4.0) {
                guard let st = readJSONFile(at: stateFile),
                    (st["phase"] as? String) == "suggesting",
                    (st["card_visible"] as? Bool) == true
                else { return false }
                return cardWindowCount(pid: appPID) > 0
            }
            guard suggesting else {
                let appState = readJSONFile(at: stateFile) ?? [:]
                record["verdict"] = "FAIL"
                record["reason"] = "Suggestion card did not enter suggesting phase (app_state=\(appState), sent=\"\(escapeForLog(sentOriginal))\")"
                record["app_state"] = appState
                scenarioResults.append(record)
                print("electron-lexical[\(mode)][\(spec.name)]: FAIL reason=\"\(record["reason"] ?? "")\"")
                continue
            }
            usleep(200_000)

            // Accept with Tab!
            postKey(48, flags: [])

            // Wait for either Lexical paragraphs matching expected OR app reporting error/idle.
            let expectedAfterJoined = spec.expectedAfterParagraphs.joined(separator: "\n")
            _ = expectedAfterJoined
            let settled = waitFor(timeout: 4.0, poll: 100_000) {
                if let st = try? httpJSON(port: editorPort, method: "GET", path: "/state"),
                    let paras = st["paragraphs"] as? [String],
                    paras == spec.expectedAfterParagraphs
                {
                    return true
                }
                if let appSt = readJSONFile(at: stateFile),
                    let phase = appSt["phase"] as? String,
                    phase == "error"
                {
                    return true
                }
                return false
            }
            _ = settled
            usleep(350_000)

            let afterState = try httpJSON(port: editorPort, method: "GET", path: "/state")
            let afterAX = probeAXFocus(pid: readyPID)
            let appStateAfter = readJSONFile(at: stateFile) ?? [:]
            let afterFields = afterState["fields"] as? [String: Any] ?? [:]
            let afterFieldA = afterFields["a"] as? [String: Any] ?? [:]
            let afterLexicalText = afterFieldA["text"] as? String ?? ""
            let afterParagraphs = afterState["paragraphs"] as? [String] ?? []
            let afterLinks = afterState["links"] as? [[String: Any]] ?? []
            let afterPills = afterState["pills"] as? [[String: Any]] ?? []
            let pasteCount = afterState["paste_count"] as? Int ?? 0
            let deleteCount = afterState["delete_count"] as? Int ?? 0
            let pasteHistory = afterState["paste_history"] as? [String] ?? []
            let deleteEvents = afterState["delete_events"] as? [String] ?? []
            let clipboardRestored = waitFor(timeout: 2.0) { clipboardString() == clipboardSentinel }
            let clipboardAfter = clipboardString() ?? ""

            record["after_lexical_text"] = afterLexicalText
            record["after_dom_inner_text"] = afterState["dom_inner_text"] as? String ?? ""
            record["after_paragraphs"] = afterParagraphs
            record["after_links"] = afterLinks
            record["after_pills"] = afterPills
            record["after_lexical_json"] = afterState["lexical_json"] ?? NSNull()
            record["after_ax"] = afterAX
            record["paste_count"] = pasteCount
            record["delete_count"] = deleteCount
            record["paste_history"] = pasteHistory
            record["delete_events"] = deleteEvents
            record["app_state_after_tab"] = appStateAfter
            record["clipboard_after"] = clipboardAfter
            record["clipboard_change_count_after"] = clipboardChangeCount()
            record["clipboard_restored"] = clipboardRestored
            record["mock_request_count_after_tab"] = mock.requestCount

            var failures: [String] = []
            if spec.expectAllParagraphsInRequest {
                for p in spec.expectedBeforeParagraphs where !p.isEmpty {
                    if !sentOriginal.contains(p) {
                        failures.append("request missing paragraph: \"\(p)\"")
                    }
                }
            }
            if afterParagraphs != spec.expectedAfterParagraphs {
                failures.append("after_paragraphs mismatch: got=\(afterParagraphs) expected=\(spec.expectedAfterParagraphs)")
            }
            if let expectedLink = spec.expectedLinkURL {
                let linkPreserved = afterLinks.contains {
                    ($0["url"] as? String) == expectedLink && ($0["text"] as? String) == expectedLink
                }
                if !linkPreserved {
                    failures.append("link not preserved: got=\(afterLinks) expected_url=\(expectedLink)")
                }
            }
            if let expectedPill = spec.expectedPillLabel {
                let pillPreserved = afterPills.contains { ($0["label"] as? String) == expectedPill }
                if !pillPreserved {
                    failures.append("pill not preserved: got=\(afterPills) expected_label=\(expectedPill)")
                }
            }
            if !clipboardRestored {
                failures.append("clipboard sentinel not restored: got=\"\(clipboardAfter)\"")
            }
            if mock.requestCount != 1 {
                failures.append("unexpected mock request count: \(mock.requestCount)")
            }

            if failures.isEmpty {
                record["verdict"] = "PASS"
                print("electron-lexical[\(mode)][\(spec.name)]: PASS paste_count=\(pasteCount) delete_count=\(deleteCount) clipboard_restored=true ax_exact_before=\(textMatchesAX)")
            } else {
                record["verdict"] = "FAIL"
                record["reason"] = failures.joined(separator: "; ")
                print("electron-lexical[\(mode)][\(spec.name)]: FAIL reason=\"\(record["reason"] ?? "")\" sent=\"\(escapeForLog(sentOriginal))\" after=\"\(escapeForLog(afterLexicalText))\" phase=\(appStateAfter["phase"] ?? "?") error=\"\(appStateAfter["error"] ?? "")\"")
            }
            fflush(stdout)
            scenarioResults.append(record)
        }
    } catch {
        let msg = (error as? VerificationFailure)?.message ?? error.localizedDescription
        writeStderr("electron-lexical[\(mode)]: FATAL: \(msg)")
        scenarioResults.append([
            "mode": mode,
            "scenario": "setup",
            "verdict": "NOT_MEASURED",
            "reason": msg,
        ])
    }

    let allPassed = !scenarioResults.isEmpty && scenarioResults.allSatisfy { ($0["verdict"] as? String) == "PASS" }
    return ModeResult(
        mode: mode,
        results: scenarioResults,
        menuProbe: menuProbe,
        readyInfo: readyInfo,
        allPassed: allPassed,
        anyAXPreconditionFailed: anyAXFailed
    )
}

private func main() -> Int32 {
    guard isHosted() else {
        writeStderr("electron-lexical guard: refusing to run outside GitHub-hosted CI")
        return 2
    }
    let options = parseOptions()
    var runs: [[String: Any]] = []
    var modesToRun: [String] = []
    switch options.mode {
    case "unforced": modesToRun = ["unforced"]
    case "forced-electron": modesToRun = ["forced-electron"]
    case "forced-renderer": modesToRun = ["forced-renderer"]
    default: modesToRun = ["unforced"]
    }

    var primaryPassed = false
    for (index, mode) in modesToRun.enumerated() {
        let res = runMode(mode: mode, options: options)
        runs.append([
            "mode": res.mode,
            "ready": res.readyInfo,
            "menu_probe": res.menuProbe,
            "all_passed": res.allPassed,
            "any_ax_precondition_failed": res.anyAXPreconditionFailed,
            "scenarios": res.results,
        ])
        if index == 0 {
            primaryPassed = res.allPassed
            if options.mode == "auto" && res.anyAXPreconditionFailed {
                print("electron-lexical: unforced mode failed AX precondition; running forced-electron control")
                let ctrl = runMode(mode: "forced-electron", options: options)
                runs.append([
                    "mode": ctrl.mode,
                    "ready": ctrl.readyInfo,
                    "menu_probe": ctrl.menuProbe,
                    "all_passed": ctrl.allPassed,
                    "any_ax_precondition_failed": ctrl.anyAXPreconditionFailed,
                    "scenarios": ctrl.results,
                ])
                if ctrl.anyAXPreconditionFailed {
                    print("electron-lexical: forced-electron control failed AX precondition; running forced-renderer control")
                    let ctrl2 = runMode(mode: "forced-renderer", options: options)
                    runs.append([
                        "mode": ctrl2.mode,
                        "ready": ctrl2.readyInfo,
                        "menu_probe": ctrl2.menuProbe,
                        "all_passed": ctrl2.allPassed,
                        "any_ax_precondition_failed": ctrl2.anyAXPreconditionFailed,
                        "scenarios": ctrl2.results,
                    ])
                }
            }
        }
    }

    let evidence: [String: Any] = [
        "suite": "electron-lexical-ax-verification",
        "timestamp": ISO8601DateFormatter().string(from: Date()),
        "primary_passed": primaryPassed,
        "runs": runs,
    ]
    let evidenceURL = options.artifactsURL.appendingPathComponent("evidence.json")
    try? writeJSON(evidence, to: evidenceURL)
    print("electron-lexical: wrote evidence to \(evidenceURL.path) primary_passed=\(primaryPassed)")
    return primaryPassed ? 0 : 1
}

exit(main())
