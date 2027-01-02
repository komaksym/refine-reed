// Synthetic native editor used only by scripts/verify-ax.sh and ExternalEditorTests.
// It exposes two real NSTextViews in a nonactivating offscreen panel and accepts
// loopback-only control requests so another process can exercise macOS AX.
import AppKit
import Darwin
import Foundation
import WebKit

private struct EditorArguments {
    var readyFile: String = ""
    var controlOnly = false
    var onscreen = false
    var webview = false
    var initialA = ""
    var initialB = ""
    var focus = "a"
}

private func parseArguments(_ arguments: [String]) -> EditorArguments {
    var parsed = EditorArguments()
    var index = 1
    while index < arguments.count {
        let argument = arguments[index]
        switch argument {
        case "--ready-file":
            index += 1
            if index < arguments.count { parsed.readyFile = arguments[index] }
        case "--control-only":
            parsed.controlOnly = true
        case "--onscreen":
            parsed.onscreen = true
        case "--webview":
            parsed.webview = true
        case "--initial-a":
            index += 1
            if index < arguments.count { parsed.initialA = arguments[index] }
        case "--initial-b":
            index += 1
            if index < arguments.count { parsed.initialB = arguments[index] }
        case "--focus":
            index += 1
            if index < arguments.count { parsed.focus = arguments[index] }
        default:
            break
        }
        index += 1
    }
    return parsed
}

private func writeError(_ message: String) {
    if let data = (message + "\n").data(using: .utf8) {
        FileHandle.standardError.write(data)
    }
}

private func jsonData(_ object: Any) -> Data {
    (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data("{}".utf8)
}

private struct ControlRequest {
    let method: String
    let path: String
    let body: Data

    var json: [String: Any] {
        (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
    }
}

private enum LoopbackServerError: Error, CustomStringConvertible {
    case socket(String)
    case notLoopback(String)

    var description: String {
        switch self {
        case .socket(let message): return "loopback socket error: \(message)"
        case .notLoopback(let message): return "loopback validation failed: \(message)"
        }
    }
}

/// Minimal HTTP/1.1 server bound only to 127.0.0.1 on an ephemeral port.
private final class LoopbackHTTPServer {
    typealias Handler = (ControlRequest) -> (status: Int, body: Data)

    let host = "127.0.0.1"
    let port: UInt16

    private let listenFD: Int32
    private let handler: Handler
    private let queue = DispatchQueue(label: "SyntheticAXEditor.control-server")
    private let lock = NSLock()
    private var stopped = false

    init(handler: @escaping Handler) throws {
        self.handler = handler
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw LoopbackServerError.socket("socket failed: \(errno)") }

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
            throw LoopbackServerError.socket("bind failed: \(code)")
        }
        guard listen(fd, 16) == 0 else {
            let code = errno
            close(fd)
            throw LoopbackServerError.socket("listen failed: \(code)")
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
            throw LoopbackServerError.socket("getsockname failed: \(code)")
        }
        guard bound.sin_family == sa_family_t(AF_INET),
            bound.sin_addr.s_addr == inet_addr("127.0.0.1")
        else {
            close(fd)
            throw LoopbackServerError.notLoopback("listener did not bind 127.0.0.1")
        }

        listenFD = fd
        port = UInt16(bigEndian: bound.sin_port)
        queue.async { [weak self] in self?.acceptLoop() }
    }

    deinit {
        stop()
    }

    func stop() {
        lock.lock()
        let alreadyStopped = stopped
        stopped = true
        lock.unlock()
        guard !alreadyStopped else { return }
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
        var timeout = timeval(tv_sec: 3, tv_usec: 0)
        _ = setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

        let separator = Data("\r\n\r\n".utf8)
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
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

        let headerText = String(decoding: data[..<headerRange.lowerBound], as: UTF8.self)
        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return }
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else { return }
        let bodyEnd = min(data.count, bodyStart + contentLength)
        let body = data.subdata(in: bodyStart..<bodyEnd)
        let request = ControlRequest(method: String(parts[0]), path: String(parts[1]), body: body)
        let response = handler(request)
        let reason =
            switch response.status {
            case 200: "OK"
            case 400: "Bad Request"
            case 404: "Not Found"
            case 405: "Method Not Allowed"
            case 503: "Service Unavailable"
            default: "Error"
            }
        let head =
            "HTTP/1.1 \(response.status) \(reason)\r\n"
            + "Content-Type: application/json\r\n"
            + "Content-Length: \(response.body.count)\r\n"
            + "Connection: close\r\n\r\n"
        var payload = Data(head.utf8)
        payload.append(response.body)
        payload.withUnsafeBytes { raw in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return }
            var offset = 0
            while offset < raw.count {
                let written = write(client, base + offset, raw.count - offset)
                if written <= 0 { break }
                offset += written
            }
        }
    }
}

@MainActor
private final class SyntheticTextView: NSTextView {
    override func keyDown(with event: NSEvent) {
        let relevant = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if event.keyCode == 0, relevant == NSEvent.ModifierFlags.command {
            selectAll(nil)
            return
        }
        super.keyDown(with: event)
    }
}

private final class WebMessageBridge: NSObject, WKScriptMessageHandler {
    var onMessage: (([String: Any]) -> Void)?

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        guard let body = message.body as? [String: Any] else { return }
        if Thread.isMainThread {
            onMessage?(body)
        } else {
            DispatchQueue.main.sync { [weak self] in
                self?.onMessage?(body)
            }
        }
    }
}

private let webEditorHTML = #"""
<!doctype html>
<html>
<head>
<meta charset="utf-8">
<style>
html, body { margin: 0; width: 100%; height: 100%; background: #1f232b; color: #f5f7fa; }
#editor {
  box-sizing: border-box;
  width: 100%;
  height: 100%;
  padding: 14px;
  outline: none;
  white-space: pre-wrap;
  word-break: break-word;
  font: 15px -apple-system, BlinkMacSystemFont, sans-serif;
}
</style>
</head>
<body>
<div id="editor" contenteditable="true" role="textbox" aria-multiline="true" aria-label="Composer" spellcheck="false"></div>
<script>
(function () {
  const editor = document.getElementById('editor');
  let text = '';
  let selStart = 0;
  let selEnd = 0;
  let applying = false;
  let pasteCount = 0;
  let deleteCount = 0;
  let lastPaste = '';

  function postState(type) {
    try {
      window.webkit.messageHandlers.editorState.postMessage({
        type: type || 'state',
        text: text,
        selection: [selStart, selEnd],
        paste_count: pasteCount,
        delete_count: deleteCount,
        last_paste: lastPaste
      });
    } catch (error) {}
  }

  function syncSelectionFromDOM() {
    const selection = window.getSelection();
    if (!selection || selection.rangeCount === 0) return;
    const range = selection.getRangeAt(0);
    if (!editor.contains(range.startContainer) || !editor.contains(range.endContainer)) return;
    const startRange = document.createRange();
    startRange.selectNodeContents(editor);
    startRange.setEnd(range.startContainer, range.startOffset);
    const start = startRange.toString().length;
    const endRange = document.createRange();
    endRange.selectNodeContents(editor);
    endRange.setEnd(range.endContainer, range.endOffset);
    const end = endRange.toString().length;
    selStart = Math.min(start, end);
    selEnd = Math.max(start, end);
  }

  function render(focus) {
    applying = true;
    if (focus) {
      try { editor.focus(); } catch (error) {}
    }
    editor.textContent = text;
    const node = editor.firstChild;
    const range = document.createRange();
    const max = text.length;
    const start = Math.max(0, Math.min(selStart, max));
    const end = Math.max(start, Math.min(selEnd, max));
    if (node && node.nodeType === Node.TEXT_NODE) {
      range.setStart(node, start);
      range.setEnd(node, end);
    } else {
      range.setStart(editor, 0);
      range.setEnd(editor, 0);
    }
    const selection = window.getSelection();
    if (selection) {
      selection.removeAllRanges();
      selection.addRange(range);
    }
    applying = false;
    postState('state');
  }

  function replaceSelection(replacement) {
    syncSelectionFromDOM();
    const max = text.length;
    const start = Math.max(0, Math.min(selStart, selEnd, max));
    const end = Math.max(start, Math.min(Math.max(selStart, selEnd), max));
    text = text.slice(0, start) + replacement + text.slice(end);
    selStart = start + replacement.length;
    selEnd = selStart;
    render(false);
  }

  function applyPaste(plain) {
    lastPaste = String(plain || '');
    pasteCount += 1;
    replaceSelection(lastPaste);
  }

  document.addEventListener('selectionchange', function () {
    if (applying) return;
    syncSelectionFromDOM();
    postState('state');
  });

  editor.addEventListener('paste', function (event) {
    event.preventDefault();
    let plain = '';
    try {
      plain = event.clipboardData ? event.clipboardData.getData('text/plain') : '';
    } catch (error) {}
    applyPaste(plain);
  });

  // Lexical-style controller: JS owns the document model and rejects raw
  // insertions, so a direct AX selected-text write cannot mutate the editor.
  editor.addEventListener('beforeinput', function (event) {
    event.preventDefault();
  });

  const observer = new MutationObserver(function () {
    if (applying) return;
    const current = editor.textContent || '';
    if (current !== text) {
      render(false);
    }
  });
  observer.observe(editor, { childList: true, characterData: true, subtree: true });

  window.__editor = {
    setText: function (value, selection) {
      if (value && typeof value === 'object') {
        if (Array.isArray(value.selection)) selection = value.selection;
        value = value.text;
      }
      text = String(value == null ? '' : value).replace(/\r\n?/g, '\n');
      if (selection && selection.length === 2) {
        selStart = Math.max(0, Math.min(Number(selection[0]), text.length));
        selEnd = Math.max(selStart, Math.min(Number(selection[1]), text.length));
      } else {
        selStart = text.length;
        selEnd = text.length;
      }
      render(true);
    },
    pasteFromMenu: function (plain) {
      applyPaste(plain);
    },
    deleteSelection: function () {
      deleteCount += 1;
      replaceSelection('');
    },
    focus: function () {
      render(true);
    }
  };

  window.addEventListener('load', function () {
    postState('ready');
  });
  postState('ready');
})();
</script>
</body>
</html>
"""#

@MainActor
private final class EditorWindowController: NSObject, NSApplicationDelegate {
    private let arguments: EditorArguments
    private var panel: SyntheticPanel?
    private var textViews: [String: NSTextView] = [:]
    private var webView: WKWebView?
    private var webBridge: WebMessageBridge?
    private var webText = ""
    private var webSelection = NSRange(location: 0, length: 0)
    private var webPasteCount = 0
    private var webDeleteCount = 0
    private var webLastPaste = ""
    private var signaledReady = false
    private var server: LoopbackHTTPServer?
    private var focusedField = "a"

    init(arguments: EditorArguments) {
        self.arguments = arguments
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            if arguments.webview {
                installMainMenu()
            }
            try buildEditor()
            try startServerAndSignalReady()
        } catch {
            writeError("SyntheticAXEditor startup failed: \(error)")
            exit(1)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    private func buildEditor() throws {
        if arguments.webview {
            try buildWebEditor()
            return
        }
        if NSApp.isActive {
            NSApp.deactivate()
        }
        let panelOrigin = arguments.onscreen ? NSPoint(x: 120, y: 120) : NSPoint(x: -20_000, y: -20_000)
        let panel = makePanel(origin: panelOrigin)

        let container = NSView(frame: NSRect(x: 0, y: 0, width: 560, height: 220))
        let fieldA = makeTextView(frame: NSRect(x: 20, y: 120, width: 520, height: 70))
        let fieldB = makeTextView(frame: NSRect(x: 20, y: 30, width: 520, height: 70))
        fieldA.string = arguments.initialA
        fieldA.setSelectedRange(NSRange(location: (arguments.initialA as NSString).length, length: 0))
        fieldB.string = arguments.initialB
        fieldB.setSelectedRange(NSRange(location: (arguments.initialB as NSString).length, length: 0))
        container.addSubview(fieldA)
        container.addSubview(fieldB)
        panel.contentView = container

        self.panel = panel
        textViews = ["a": fieldA, "b": fieldB]
        focusedField = arguments.focus == "b" ? "b" : "a"

        panel.orderFrontRegardless()
        if !panel.isKeyWindow {
            panel.makeKey()
        }
        let target = textViews[focusedField] ?? fieldA
        _ = panel.makeFirstResponder(target)
        panel.displayIfNeeded()
        if NSApp.isActive {
            NSApp.deactivate()
        }
    }

    private func makeTextView(frame: NSRect) -> NSTextView {
        let textView = SyntheticTextView(frame: frame)
        textView.isEditable = true
        textView.isSelectable = true
        textView.isRichText = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.font = NSFont.systemFont(ofSize: 15)
        textView.drawsBackground = false
        return textView
    }

    private func makePanel(origin: NSPoint) -> SyntheticPanel {
        let panel = SyntheticPanel(
            contentRect: NSRect(origin: origin, size: NSSize(width: 560, height: 220)),
            styleMask: [.titled, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.title = "Synthetic AX Editor"
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.isOpaque = false
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        return panel
    }

    private func installMainMenu() {
        let mainMenu = NSMenu()
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu(title: "SyntheticAXEditor")
        appMenu.addItem(
            withTitle: "Quit Synthetic AX Editor",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        appMenuItem.submenu = appMenu

        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: "Edit")
        editMenu.autoenablesItems = false
        let pasteItem = NSMenuItem(
            title: "Paste",
            action: #selector(menuPaste(_:)),
            keyEquivalent: "v"
        )
        pasteItem.target = self
        pasteItem.keyEquivalentModifierMask = [.command]
        pasteItem.isEnabled = true
        editMenu.addItem(pasteItem)
        let deleteItem = NSMenuItem(
            title: "Delete",
            action: #selector(menuDelete(_:)),
            keyEquivalent: ""
        )
        deleteItem.target = self
        deleteItem.isEnabled = true
        editMenu.addItem(deleteItem)
        editMenuItem.submenu = editMenu
        NSApp.mainMenu = mainMenu
    }

    private func buildWebEditor() throws {
        if NSApp.isActive {
            NSApp.deactivate()
        }
        let origin = arguments.onscreen ? NSPoint(x: 120, y: 120) : NSPoint(x: -20_000, y: -20_000)
        let panel = makePanel(origin: origin)
        let configuration = WKWebViewConfiguration()
        let bridge = WebMessageBridge()
        bridge.onMessage = { [weak self] body in
            MainActor.assumeIsolated {
                self?.handleWebState(body)
            }
        }
        configuration.userContentController.add(bridge, name: "editorState")
        let webView = WKWebView(
            frame: NSRect(x: 0, y: 0, width: 560, height: 220),
            configuration: configuration
        )
        webView.autoresizingMask = [.width, .height]
        panel.contentView = webView
        self.panel = panel
        self.webView = webView
        self.webBridge = bridge
        focusedField = "a"
        panel.orderFrontRegardless()
        if !panel.isKeyWindow {
            panel.makeKey()
        }
        _ = panel.makeFirstResponder(webView)
        panel.displayIfNeeded()
        if NSApp.isActive {
            NSApp.deactivate()
        }
        _ = webView.loadHTMLString(webEditorHTML, baseURL: nil)
    }

    @objc private func menuPaste(_ sender: Any?) {
        if NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: sender) {
            return
        }
        guard let pasteboardString = NSPasteboard.general.string(forType: .string) else { return }
        let payload = try? JSONSerialization.data(withJSONObject: ["text": pasteboardString])
        let raw = payload.flatMap { String(data: $0, encoding: .utf8) } ?? "{\"text\":\"\"}"
        webView?.evaluateJavaScript("window.__editor && window.__editor.pasteFromMenu(\(raw))", completionHandler: nil)
    }

    @objc private func menuDelete(_ sender: Any?) {
        webView?.evaluateJavaScript("window.__editor && window.__editor.deleteSelection()", completionHandler: nil)
    }

    private func handleWebState(_ body: [String: Any]) {
        if let text = body["text"] as? String {
            webText = text
        }
        if let selection = body["selection"] as? [Any], selection.count == 2 {
            let location = (selection[0] as? NSNumber)?.intValue ?? (selection[0] as? Int) ?? 0
            let length = (selection[1] as? NSNumber)?.intValue ?? (selection[1] as? Int) ?? 0
            webSelection = NSRange(location: max(0, location), length: max(0, length))
        }
        if let count = body["paste_count"] as? NSNumber {
            webPasteCount = count.intValue
        } else if let count = body["paste_count"] as? Int {
            webPasteCount = count
        }
        if let count = body["delete_count"] as? NSNumber {
            webDeleteCount = count.intValue
        } else if let count = body["delete_count"] as? Int {
            webDeleteCount = count
        }
        if let paste = body["last_paste"] as? String {
            webLastPaste = paste
        }
        if (body["type"] as? String) == "ready" {
            do {
                try signalReadyIfNeeded()
            } catch {
                writeError("SyntheticAXEditor webview ready failed: \(error)")
                exit(1)
            }
        }
    }

    private func startServerAndSignalReady() throws {
        let server = try LoopbackHTTPServer { [weak self] request in
            guard let self else {
                return (503, jsonData(["ok": false, "error": "editor unavailable"]))
            }
            return DispatchQueue.main.sync {
                MainActor.assumeIsolated {
                    self.handle(request)
                }
            }
        }
        self.server = server
        if !arguments.webview {
            try signalReadyIfNeeded()
        }
    }

    private func signalReadyIfNeeded() throws {
        guard !signaledReady else { return }
        guard let server, let panel else { throw LoopbackServerError.socket("panel missing") }
        signaledReady = true
        let payload: [String: Any] = [
            "pid": Int(getpid()),
            "bundle_id": Bundle.main.bundleIdentifier ?? "",
            "mode": "editor",
            "editor": arguments.webview ? "wkwebview-contenteditable" : "nstextview",
            "bind_host": server.host,
            "bind_port": Int(server.port),
            "window_is_key": panel.isKeyWindow,
            "first_responder": String(describing: type(of: panel.firstResponder as Any)),
        ]
        try writeReadyFile(payload)
    }

    private func writeReadyFile(_ payload: [String: Any]) throws {
        guard !arguments.readyFile.isEmpty else {
            throw LoopbackServerError.socket("--ready-file is required")
        }
        let url = URL(fileURLWithPath: arguments.readyFile)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let data = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: url, options: .atomic)
    }

    private func handle(_ request: ControlRequest) -> (status: Int, body: Data) {
        switch (request.method, request.path) {
        case ("GET", "/state"):
            return (200, jsonData(statePayload()))
        case ("POST", "/text"):
            return handleSetText(request.json)
        case ("POST", "/focus"):
            return handleFocus(request.json)
        case ("POST", "/activate"):
            return handleActivate(request.json)
        default:
            return (404, jsonData(["ok": false, "error": "unknown endpoint"]))
        }
    }

    private func statePayload() -> [String: Any] {
        if arguments.webview {
            let fields: [String: Any] = [
                "a": [
                    "text": webText,
                    "selection": [webSelection.location, webSelection.length],
                ]
            ]
            return [
                "ok": true,
                "pid": Int(getpid()),
                "bundle_id": Bundle.main.bundleIdentifier ?? "",
                "mode": "editor",
                "editor": "wkwebview-contenteditable",
                "bind_host": server?.host ?? "127.0.0.1",
                "bind_port": Int(server?.port ?? 0),
                "is_active": NSApp.isActive,
                "window_is_key": panel?.isKeyWindow ?? false,
                "window_is_visible": panel?.isVisible ?? false,
                "focused_field": focusedField,
                "frontmost_pid": Int(NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0),
                "fields": fields,
                "paste_count": webPasteCount,
                "delete_count": webDeleteCount,
                "last_paste": webLastPaste,
            ]
        }
        var fields: [String: Any] = [:]
        for key in ["a", "b"] {
            guard let textView = textViews[key] else { continue }
            let selection = textView.selectedRange()
            fields[key] = [
                "text": textView.string,
                "selection": [selection.location, selection.length],
            ]
        }
        let responderField: String? = {
            guard let responder = panel?.firstResponder as? NSTextView else { return nil }
            return textViews.first(where: { $0.value === responder })?.key
        }()
        return [
            "ok": true,
            "pid": Int(getpid()),
            "bundle_id": Bundle.main.bundleIdentifier ?? "",
            "mode": "editor",
            "editor": "nstextview",
            "bind_host": server?.host ?? "127.0.0.1",
            "bind_port": Int(server?.port ?? 0),
            "is_active": NSApp.isActive,
            "window_is_key": panel?.isKeyWindow ?? false,
            "window_is_visible": panel?.isVisible ?? false,
            "focused_field": responderField ?? focusedField,
            "frontmost_pid": Int(NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0),
            "fields": fields,
        ]
    }

    private func handleSetText(_ json: [String: Any]) -> (status: Int, body: Data) {
        guard let field = json["field"] as? String else {
            return (400, jsonData(["ok": false, "error": "field is required"]))
        }
        guard let text = json["text"] as? String else {
            return (400, jsonData(["ok": false, "error": "text is required"]))
        }
        if arguments.webview {
            guard field == "a" else {
                return (400, jsonData(["ok": false, "error": "field must be a"]))
            }
            let length = (text as NSString).length
            var location = length
            var selectionLength = 0
            if let raw = json["selection"] as? [Int], raw.count == 2 {
                location = min(max(0, raw[0]), length)
                selectionLength = min(max(0, raw[1]), length - location)
            }
            webText = text
            webSelection = NSRange(location: location, length: selectionLength)
            let payload: [String: Any] = [
                "text": text,
                "selection": [location, selectionLength],
            ]
            let data = (try? JSONSerialization.data(withJSONObject: payload)) ?? Data("{}".utf8)
            let literal = String(data: data, encoding: .utf8) ?? "{}"
            webView?.evaluateJavaScript("window.__editor && window.__editor.setText(\(literal))", completionHandler: nil)
            return (200, jsonData(["ok": true, "field": field]))
        }
        guard let textView = textViews[field] else {
            return (400, jsonData(["ok": false, "error": "field must be a or b"]))
        }
        textView.string = text
        let length = (text as NSString).length
        var location = length
        var selectionLength = 0
        if let raw = json["selection"] as? [Int], raw.count == 2 {
            location = min(max(0, raw[0]), length)
            selectionLength = min(max(0, raw[1]), length - location)
        }
        textView.setSelectedRange(NSRange(location: location, length: selectionLength))
        NSAccessibility.post(element: textView, notification: .valueChanged)
        return (200, jsonData(["ok": true, "field": field]))
    }

    private func handleFocus(_ json: [String: Any]) -> (status: Int, body: Data) {
        if arguments.webview {
            if let field = json["field"] as? String, field != "a" {
                return (400, jsonData(["ok": false, "error": "field must be a"]))
            }
            guard let panel, let webView else {
                return (503, jsonData(["ok": false, "error": "editor unavailable"]))
            }
            focusedField = "a"
            let becameFirstResponder = panel.makeFirstResponder(webView)
            webView.evaluateJavaScript("window.__editor && window.__editor.focus()", completionHandler: nil)
            NSAccessibility.post(element: NSApplication.shared, notification: .focusedUIElementChanged)
            return (
                200,
                jsonData(["ok": true, "focused_field": "a", "first_responder": becameFirstResponder])
            )
        }
        guard let field = json["field"] as? String, let textView = textViews[field], let panel else {
            return (400, jsonData(["ok": false, "error": "field must be a or b"]))
        }
        focusedField = field
        let becameFirstResponder = panel.makeFirstResponder(textView)
        NSAccessibility.post(element: NSApplication.shared, notification: .focusedUIElementChanged)
        return (200, jsonData(["ok": true, "focused_field": field, "first_responder": becameFirstResponder]))
    }

    private func handleActivate(_ json: [String: Any]) -> (status: Int, body: Data) {
        if arguments.webview {
            if let field = json["field"] as? String, field != "a" {
                return (400, jsonData(["ok": false, "error": "field must be a"]))
            }
            guard let panel, let webView else {
                return (503, jsonData(["ok": false, "error": "editor unavailable"]))
            }
            focusedField = "a"
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
            _ = panel.makeFirstResponder(webView)
            webView.evaluateJavaScript("window.__editor && window.__editor.focus()", completionHandler: nil)
            NSAccessibility.post(element: NSApplication.shared, notification: .focusedUIElementChanged)
            return (
                200,
                jsonData([
                    "ok": true,
                    "focused_field": "a",
                    "is_active": NSApp.isActive,
                    "window_is_key": panel.isKeyWindow,
                ])
            )
        }
        guard let panel else {
            return (503, jsonData(["ok": false, "error": "editor unavailable"]))
        }
        if let field = json["field"] as? String {
            guard let textView = textViews[field] else {
                return (400, jsonData(["ok": false, "error": "field must be a or b"]))
            }
            focusedField = field
            _ = panel.makeFirstResponder(textView)
        }
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        if let target = textViews[focusedField] ?? textViews["a"] {
            _ = panel.makeFirstResponder(target)
        }
        NSAccessibility.post(element: NSApplication.shared, notification: .focusedUIElementChanged)
        return (
            200,
            jsonData([
                "ok": true,
                "focused_field": focusedField,
                "is_active": NSApp.isActive,
                "window_is_key": panel.isKeyWindow,
            ])
        )
    }
}

@MainActor
private final class SyntheticPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

@MainActor
private final class ControlOnlyHost {
    private let arguments: EditorArguments
    private var server: LoopbackHTTPServer?

    init(arguments: EditorArguments) {
        self.arguments = arguments
    }

    func start() throws {
        var serverRef: LoopbackHTTPServer?
        let server = try LoopbackHTTPServer { request in
            switch (request.method, request.path) {
            case ("GET", "/state"):
                return (
                    200,
                    jsonData([
                        "ok": true,
                        "pid": Int(getpid()),
                        "bundle_id": Bundle.main.bundleIdentifier ?? "",
                        "mode": "control-only",
                        "bind_host": serverRef?.host ?? "127.0.0.1",
                        "bind_port": Int(serverRef?.port ?? 0),
                    ])
                )
            case ("POST", "/text"), ("POST", "/focus"), ("POST", "/activate"):
                return (503, jsonData(["ok": false, "error": "editor mode required"]))
            default:
                return (404, jsonData(["ok": false, "error": "unknown endpoint"]))
            }
        }
        serverRef = server
        self.server = server
        guard !arguments.readyFile.isEmpty else {
            throw LoopbackServerError.socket("--ready-file is required")
        }
        let payload: [String: Any] = [
            "pid": Int(getpid()),
            "bundle_id": Bundle.main.bundleIdentifier ?? "",
            "mode": "control-only",
            "bind_host": server.host,
            "bind_port": Int(server.port),
        ]
        let url = URL(fileURLWithPath: arguments.readyFile)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let data = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: url, options: .atomic)
    }
}

private let parsedArguments = parseArguments(CommandLine.arguments)
if parsedArguments.readyFile.isEmpty {
    writeError(
        "usage: SyntheticAXEditor --ready-file <path> [--control-only] [--onscreen] [--webview] [--initial-a text] [--initial-b text] [--focus a|b]"
    )
    exit(2)
}

MainActor.assumeIsolated {
    if parsedArguments.controlOnly {
        let host = ControlOnlyHost(arguments: parsedArguments)
        do {
            try host.start()
        } catch {
            writeError("SyntheticAXEditor control-only failed: \(error)")
            exit(1)
        }
        dispatchMain()
    } else {
        let application = NSApplication.shared
        let delegate = EditorWindowController(arguments: parsedArguments)
        application.delegate = delegate
        application.setActivationPolicy(parsedArguments.webview ? .regular : .accessory)
        application.run()
    }
}
