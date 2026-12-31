import AppKit
import ApplicationServices
import Carbon
import Darwin
import Foundation
import Network
import ReedCore
import Testing

@testable import ReedKit

private enum AXHarnessEnvironment {
    static let fixturePathKey = "REED_AX_FIXTURE_EXECUTABLE"
    static let evidenceDirectoryKey = "REED_AX_EVIDENCE_DIR"
    static let expectedBundleID = "com.refinereed.fixture.SyntheticAXEditor"

    static var isRequested: Bool {
        guard let value = ProcessInfo.processInfo.environment[fixturePathKey] else { return false }
        return !value.isEmpty
    }

    static func requireFixturePath() throws -> String {
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment[fixturePathKey], !path.isEmpty else {
            throw AXHarnessFailure.prerequisite(
                "\(fixturePathKey) is not set. Run scripts/verify-ax.sh, which builds the synthetic editor helper and sets this variable."
            )
        }
        guard FileManager.default.isExecutableFile(atPath: path) else {
            throw AXHarnessFailure.prerequisite(
                "Synthetic editor helper is not executable at \(path). Run scripts/verify-ax.sh to rebuild it."
            )
        }
        guard AXIsProcessTrusted() else {
            throw AXHarnessFailure.prerequisite(
                "Accessibility trust is missing for the swift test runner (AXIsProcessTrusted=false). scripts/verify-ax.sh never changes permissions. Run this harness in a dedicated macOS VM or a pre-trusted test environment where Accessibility is granted to the test runner."
            )
        }
        return path
    }
}

private enum AXHarnessFailure: Error, CustomStringConvertible, LocalizedError {
    case prerequisite(String)
    case protocolViolation(String)

    var description: String {
        switch self {
        case .prerequisite(let message):
            return "AX PREREQUISITE UNMET: \(message)"
        case .protocolViolation(let message):
            return "AX harness failure: \(message)"
        }
    }

    var errorDescription: String? { description }
}

private func suggestionJSON(_ suggestion: String, _ explanation: String, _ category: String) -> String {
    let object: [String: String] = [
        "suggestion": suggestion,
        "explanation": explanation,
        "category": category,
    ]
    let data = (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
    return String(data: data, encoding: .utf8) ?? "{}"
}

private func requestUserText(_ request: MockHTTPRequest) -> String {
    let messages = request.jsonBody["messages"] as? [[String: Any]] ?? []
    return messages.last?["content"] as? String ?? ""
}

private final class ResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var resumed = false

    func run(_ body: () -> Void) {
        lock.lock()
        defer { lock.unlock() }
        guard !resumed else { return }
        resumed = true
        body()
    }
}

/// Loopback-only mock OpenRouter endpoint for the cross-process AX harness.
private final class LoopbackMockOpenRouter: @unchecked Sendable {
    let host = "127.0.0.1"
    let handler: @Sendable (MockHTTPRequest) -> MockHTTPResponse

    private let queue = DispatchQueue(label: "ReedTests.LoopbackMockOpenRouter")
    private let handlerQueue = DispatchQueue(
        label: "ReedTests.LoopbackMockOpenRouter.handler",
        attributes: .concurrent
    )
    private let lock = NSLock()
    private var listener: NWListener?
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    private var recordedRequests: [MockHTTPRequest] = []
    private var boundPort: UInt16 = 0

    init(handler: @escaping @Sendable (MockHTTPRequest) -> MockHTTPResponse) {
        self.handler = handler
    }

    var requests: [MockHTTPRequest] {
        lock.lock()
        defer { lock.unlock() }
        return recordedRequests
    }

    var port: UInt16 {
        lock.lock()
        defer { lock.unlock() }
        return boundPort
    }

    var baseURL: URL {
        URL(string: "http://127.0.0.1:\(port)")!
    }

    func start() async throws {
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let newListener = try NWListener(using: parameters)
        listener = newListener
        let once = ResumeOnce()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            newListener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    once.run {
                        self?.lock.lock()
                        self?.boundPort = newListener.port?.rawValue ?? 0
                        self?.lock.unlock()
                        continuation.resume()
                    }
                case .failed(let error):
                    once.run { continuation.resume(throwing: error) }
                case .cancelled:
                    once.run { continuation.resume(throwing: CancellationError()) }
                default:
                    break
                }
            }
            newListener.newConnectionHandler = { [weak self] connection in
                self?.accept(connection)
            }
            newListener.start(queue: self.queue)
        }
    }

    func stop() {
        lock.lock()
        let currentListener = listener
        let currentConnections = connections.values
        listener = nil
        connections.removeAll()
        lock.unlock()
        for connection in currentConnections { connection.cancel() }
        currentListener?.cancel()
    }

    private func accept(_ connection: NWConnection) {
        lock.lock()
        connections[ObjectIdentifier(connection)] = connection
        lock.unlock()
        connection.start(queue: queue)
        receive(connection, buffer: Data())
    }

    private func receive(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 128 * 1024) {
            [weak self] data, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }
            var accumulated = buffer
            if let data { accumulated.append(data) }
            if let request = Self.parse(accumulated) {
                self.respond(to: request, on: connection)
            } else if isComplete || error != nil {
                connection.cancel()
            } else {
                self.receive(connection, buffer: accumulated)
            }
        }
    }

    private func respond(to request: MockHTTPRequest, on connection: NWConnection) {
        lock.lock()
        recordedRequests.append(request)
        lock.unlock()

        let handler = self.handler
        handlerQueue.async { [weak self] in
            let response = handler(request)
            guard let self else { return }
            var head = "HTTP/1.1 \(response.status) \(Self.reason(for: response.status))\r\n"
            var headers = response.headers
            headers["Content-Length"] = "\(response.body.count)"
            headers["Connection"] = "close"
            for (key, value) in headers {
                head += "\(key): \(value)\r\n"
            }
            head += "\r\n"
            var payload = Data(head.utf8)
            payload.append(response.body)
            connection.send(
                content: payload,
                completion: .contentProcessed { [weak self] _ in
                    connection.cancel()
                    guard let self else { return }
                    self.lock.lock()
                    self.connections.removeValue(forKey: ObjectIdentifier(connection))
                    self.lock.unlock()
                }
            )
        }
    }

    private static func parse(_ data: Data) -> MockHTTPRequest? {
        let separator = Data("\r\n\r\n".utf8)
        guard let headerRange = data.range(of: separator) else { return nil }
        let headerData = data[..<headerRange.lowerBound]
        guard let headerText = String(data: headerData, encoding: .utf8) else { return nil }
        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return nil }
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else { return nil }
        let method = String(parts[0])
        let path = String(parts[1])
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[key] = value
        }
        let contentLength = Int(headers["content-length"] ?? "0") ?? 0
        let bodyStart = headerRange.upperBound
        let bodyEnd = bodyStart + contentLength
        guard data.count >= bodyEnd else { return nil }
        let body = Data(data[bodyStart..<bodyEnd])
        return MockHTTPRequest(method: method, path: path, headers: headers, body: body)
    }

    private static func reason(for status: Int) -> String {
        switch status {
        case 200: return "OK"
        case 401: return "Unauthorized"
        case 402: return "Payment Required"
        case 429: return "Too Many Requests"
        case 500: return "Internal Server Error"
        default: return "Response"
        }
    }
}

private struct EditorFieldState {
    let text: String
    let selection: NSRange
}

private struct EditorState {
    let pid: Int
    let bundleID: String
    let mode: String
    let bindHost: String
    let bindPort: Int
    let isActive: Bool
    let focusedField: String?
    let frontmostPID: Int
    let fields: [String: EditorFieldState]

    init(json: [String: Any]) throws {
        guard
            let pid = json["pid"] as? Int,
            let bundleID = json["bundle_id"] as? String,
            let mode = json["mode"] as? String,
            let bindHost = json["bind_host"] as? String,
            let bindPort = json["bind_port"] as? Int,
            let isActive = json["is_active"] as? Bool,
            let frontmostPID = json["frontmost_pid"] as? Int,
            let rawFields = json["fields"] as? [String: Any]
        else {
            throw AXHarnessFailure.protocolViolation("Invalid helper state payload: \(json)")
        }
        var parsedFields: [String: EditorFieldState] = [:]
        for (key, rawValue) in rawFields {
            guard
                let field = rawValue as? [String: Any],
                let text = field["text"] as? String,
                let selection = field["selection"] as? [Int],
                selection.count == 2
            else {
                throw AXHarnessFailure.protocolViolation("Invalid helper field state for \(key)")
            }
            parsedFields[key] = EditorFieldState(
                text: text,
                selection: NSRange(location: selection[0], length: selection[1])
            )
        }
        self.pid = pid
        self.bundleID = bundleID
        self.mode = mode
        self.bindHost = bindHost
        self.bindPort = bindPort
        self.isActive = isActive
        self.focusedField = json["focused_field"] as? String
        self.frontmostPID = frontmostPID
        self.fields = parsedFields
    }
}

private struct LoopbackControlClient: Sendable {
    let port: UInt16
    let transport: URLSessionTransport

    init(port: UInt16) {
        self.port = port
        self.transport = makeTestTransport(timeout: 2)
    }

    func call(_ method: String, _ path: String, body: [String: Any]? = nil) async throws -> [String: Any] {
        guard let url = URL(string: "http://127.0.0.1:\(port)\(path)") else {
            throw AXHarnessFailure.protocolViolation("Invalid loopback helper URL")
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 2
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, response) = try await transport.send(request)
        guard (200..<300).contains(response.statusCode) else {
            let text = String(data: data, encoding: .utf8) ?? ""
            throw AXHarnessFailure.protocolViolation(
                "Helper \(method) \(path) returned HTTP \(response.statusCode): \(text)"
            )
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AXHarnessFailure.protocolViolation("Helper \(method) \(path) returned non-object JSON")
        }
        return json
    }
}

@MainActor
private final class SyntheticEditorFixture {
    let process: Process
    let pid: Int32
    let directory: URL
    let logURL: URL
    let control: LoopbackControlClient
    let bindPort: Int

    private let logHandle: FileHandle
    private var didShutdown = false

    private init(
        process: Process,
        pid: Int32,
        directory: URL,
        logURL: URL,
        logHandle: FileHandle,
        control: LoopbackControlClient,
        bindPort: Int
    ) {
        self.process = process
        self.pid = pid
        self.directory = directory
        self.logURL = logURL
        self.logHandle = logHandle
        self.control = control
        self.bindPort = bindPort
    }

    static func launch(
        fixturePath: String,
        initialA: String = "",
        initialB: String = "",
        focus: String = "a"
    ) async throws -> SyntheticEditorFixture {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "refine-reed-ax-\(UUID().uuidString)",
            isDirectory: true
        )
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let readyURL = directory.appendingPathComponent("ready.json")
        let logURL = directory.appendingPathComponent("editor.log")
        guard FileManager.default.createFile(atPath: logURL.path, contents: nil) else {
            throw AXHarnessFailure.protocolViolation("Could not create helper log file")
        }
        let logHandle = try FileHandle(forWritingTo: logURL)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: fixturePath)
        process.arguments = [
            "--ready-file", readyURL.path,
            "--initial-a", initialA,
            "--initial-b", initialB,
            "--focus", focus,
        ]
        process.standardOutput = logHandle
        process.standardError = logHandle
        do {
            try process.run()
        } catch {
            try? logHandle.close()
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
        let pid = process.processIdentifier
        var launched = false
        defer {
            if !launched {
                stopProcess(process, logHandle: logHandle)
                try? FileManager.default.removeItem(at: directory)
            }
        }
        guard pid != getpid() else {
            throw AXHarnessFailure.protocolViolation("Synthetic editor did not get a separate PID")
        }

        let deadline = Date().addingTimeInterval(5)
        var readyJSON: [String: Any]?
        while Date() < deadline {
            if FileManager.default.fileExists(atPath: readyURL.path),
                let data = try? Data(contentsOf: readyURL),
                let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            {
                readyJSON = object
                break
            }
            if !process.isRunning {
                let log = (try? String(contentsOf: logURL, encoding: .utf8)) ?? ""
                throw AXHarnessFailure.protocolViolation(
                    "Synthetic editor exited before ready (status \(process.terminationStatus)): \(log)"
                )
            }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        guard let readyJSON else {
            throw AXHarnessFailure.protocolViolation("Synthetic editor did not write its ready file in time")
        }
        guard
            let readyPID = readyJSON["pid"] as? Int,
            readyPID == Int(pid),
            let mode = readyJSON["mode"] as? String,
            mode == "editor",
            let bindHost = readyJSON["bind_host"] as? String,
            bindHost == "127.0.0.1",
            let bindPort = readyJSON["bind_port"] as? Int,
            (1...65_535).contains(bindPort),
            let bundleID = readyJSON["bundle_id"] as? String,
            bundleID == AXHarnessEnvironment.expectedBundleID
        else {
            throw AXHarnessFailure.protocolViolation("Invalid helper ready file: \(readyJSON)")
        }
        let control = LoopbackControlClient(port: UInt16(bindPort))
        let fixture = SyntheticEditorFixture(
            process: process,
            pid: pid,
            directory: directory,
            logURL: logURL,
            logHandle: logHandle,
            control: control,
            bindPort: bindPort
        )
        let state = try await fixture.state()
        guard
            state.pid == Int(pid),
            state.bundleID == AXHarnessEnvironment.expectedBundleID,
            state.mode == "editor",
            state.bindHost == "127.0.0.1",
            state.bindPort == bindPort
        else {
            fixture.shutdown()
            throw AXHarnessFailure.protocolViolation("Synthetic editor state did not match its ready file")
        }
        launched = true
        return fixture
    }

    func state() async throws -> EditorState {
        let json = try await control.call("GET", "/state")
        return try EditorState(json: json)
    }

    func setText(field: String, text: String, selection: NSRange) async throws {
        let response = try await control.call(
            "POST",
            "/text",
            body: [
                "field": field,
                "text": text,
                "selection": [selection.location, selection.length],
            ]
        )
        guard response["ok"] as? Bool == true else {
            throw AXHarnessFailure.protocolViolation("Helper rejected setText for \(field)")
        }
    }

    func focus(field: String) async throws {
        let response = try await control.call("POST", "/focus", body: ["field": field])
        guard response["ok"] as? Bool == true else {
            throw AXHarnessFailure.protocolViolation("Helper rejected focus for \(field)")
        }
    }

    func shutdown() {
        guard !didShutdown else { return }
        didShutdown = true
        Self.stopProcess(process, logHandle: logHandle)
        try? FileManager.default.removeItem(at: directory)
    }

    private static func stopProcess(_ process: Process, logHandle: FileHandle) {
        if process.isRunning {
            process.terminate()
        }
        let deadline = Date().addingTimeInterval(2)
        while process.isRunning && Date() < deadline {
            usleep(10_000)
        }
        if process.isRunning {
            kill(process.processIdentifier, SIGKILL)
        }
        process.waitUntilExit()
        try? logHandle.close()
    }
}

@MainActor
private final class EventRecorder {
    var snapshots: [FieldSnapshot] = []
    var phases: [WatcherPhase] = []
    var applied: [AppliedSuggestion] = []
}

@MainActor
private final class PolicyGate {
    var allowSyntheticEditor = false
}

private struct ExternalEditorHarness {
    let watcher: AccessibilityWatcher
    let surface: AXTextSurface
    let coordinator: SuggestionCoordinator
    let history: HistoryStore
    let recorder: EventRecorder
    let gate: PolicyGate
}

@MainActor
private func makeHarness(
    server: LoopbackMockOpenRouter,
    editor: SyntheticEditorFixture
) throws -> ExternalEditorHarness {
    let history = try HistoryStore(path: ":memory:")
    let gate = PolicyGate()
    let workspace = FakeWorkspace()
    workspace.trusted = AXIsProcessTrusted()
    let watcher = AccessibilityWatcher(
        policyProvider: {
            if gate.allowSyntheticEditor { return ExclusionPolicy() }
            return ExclusionPolicy(excludedBundleIDs: ["*"])
        },
        workspace: workspace,
        ax: SystemAXBridge(),
        observation: SystemAXObservation()
    )
    let surface = AXTextSurface(watcher: watcher)
    let config = AppConfig(modelID: "google/gemma-4-26b-a4b-it")
    let client = OpenRouterClient(
        transport: makeTestTransport(timeout: 4),
        endpoint: server.baseURL.appendingPathComponent("api/v1/chat/completions")
    )
    let coordinator = SuggestionCoordinator(
        client: client,
        configProvider: { config },
        apiKeyProvider: { "fixture-key-not-real" },
        surface: surface,
        history: history,
        now: { makeDate(2026, 12, 23, 12) },
        cleanDismissNanoseconds: 100_000_000
    )
    let recorder = EventRecorder()
    coordinator.onStateChange = { recorder.phases.append($0) }
    coordinator.onSuggestionApplied = { recorder.applied.append($0) }

    // Start while every app is excluded so the real frontmost app can never
    // emit field snapshots or upload private text into this test process.
    watcher.start()
    guard watcher.isRunning else {
        watcher.stop()
        throw AXHarnessFailure.protocolViolation("AccessibilityWatcher did not start")
    }
    watcher.onFieldChanged = { snapshot in
        recorder.snapshots.append(snapshot)
        coordinator.fieldChanged(snapshot)
    }
    watcher.onSelectionChanged = { range in
        coordinator.selectionChanged(range)
    }
    watcher.onFocusLost = {
        coordinator.focusLost()
    }

    gate.allowSyntheticEditor = true
    guard NSRunningApplication(processIdentifier: editor.pid) != nil else {
        watcher.stop()
        throw AXHarnessFailure.protocolViolation("Could not resolve synthetic editor NSRunningApplication")
    }
    // Model the activation notification without bringing the synthetic editor
    // to the foreground; all AX reads, observers and writes stay cross-process.
    workspace.activate(
        AXAppIdentity(pid: editor.pid, bundleID: AXHarnessEnvironment.expectedBundleID)
    )
    return ExternalEditorHarness(
        watcher: watcher,
        surface: surface,
        coordinator: coordinator,
        history: history,
        recorder: recorder,
        gate: gate
    )
}

@MainActor
private func spinMainRunLoop(_ seconds: TimeInterval) {
    _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(seconds))
}

@MainActor
private func pumpUntil(
    timeout: TimeInterval = 4,
    _ condition: @MainActor () -> Bool
) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if condition() { return true }
        spinMainRunLoop(0.002)
        try? await Task.sleep(nanoseconds: 5_000_000)
    }
    return condition()
}

@MainActor
private func pumpBriefly(_ seconds: TimeInterval) async {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        spinMainRunLoop(0.002)
        try? await Task.sleep(nanoseconds: 5_000_000)
    }
}

@MainActor
private func pumpEventsUntil(
    timeout: TimeInterval = 4,
    _ condition: @MainActor () -> Bool
) async -> Bool {
    let app = NSApplication.shared
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if condition() { return true }
        while let event = app.nextEvent(
            matching: .any,
            until: nil,
            inMode: .default,
            dequeue: true
        ) {
            app.sendEvent(event)
            if condition() { return true }
        }
        spinMainRunLoop(0.002)
        try? await Task.sleep(nanoseconds: 5_000_000)
    }
    return condition()
}

private func postGlobalKey(virtualKey: CGKeyCode, flags: CGEventFlags = []) throws {
    guard
        let down = CGEvent(keyboardEventSource: nil, virtualKey: virtualKey, keyDown: true),
        let up = CGEvent(keyboardEventSource: nil, virtualKey: virtualKey, keyDown: false)
    else {
        throw AXHarnessFailure.protocolViolation("Could not synthesize CGEvent for key \(virtualKey)")
    }
    down.flags = flags
    up.flags = flags
    down.post(tap: .cghidEventTap)
    up.post(tap: .cghidEventTap)
}

private func writeEvidence(_ name: String, payload: [String: Any]) throws {
    guard
        let directoryPath = ProcessInfo.processInfo.environment[AXHarnessEnvironment.evidenceDirectoryKey],
        !directoryPath.isEmpty
    else { return }
    let directory = URL(fileURLWithPath: directoryPath, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    var enriched = payload
    enriched["test"] = name
    enriched["timestamp"] = ISO8601DateFormatter().string(from: Date())
    let data = try JSONSerialization.data(withJSONObject: enriched, options: [.prettyPrinted, .sortedKeys])
    try data.write(to: directory.appendingPathComponent("\(name).json"), options: .atomic)
}

@Suite("Loopback harness self-check")
struct AXHarnessLoopbackSelfTests {
    @Test("Loopback mock OpenRouter binds 127.0.0.1 and answers the chat contract")
    func loopbackMockServerResponds() async throws {
        let server = LoopbackMockOpenRouter { _ in
            .chatCompletion(
                content: suggestionJSON(
                    "Lubię kawę.",
                    "Poprawiono diakrytyki.",
                    "spelling"
                )
            )
        }
        try await server.start()
        defer { server.stop() }
        #expect(server.host == "127.0.0.1")
        #expect(server.port > 0)
        #expect(server.baseURL.host == "127.0.0.1")

        var request = URLRequest(url: server.baseURL.appendingPathComponent("api/v1/chat/completions"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(#"{"fixture":true}"#.utf8)
        let transport = makeTestTransport(timeout: 2)
        let (data, response) = try await transport.send(request)
        #expect(response.statusCode == 200)
        #expect(String(data: data, encoding: .utf8)?.contains("chat.completion") == true)
        #expect(server.requests.count == 1)
        #expect(server.requests.first?.method == "POST")
        #expect(server.requests.first?.path == "/api/v1/chat/completions")
    }
}

@Suite(
    "External synthetic native editor AX integration",
    .serialized,
    .enabled(
        if: AXHarnessEnvironment.isRequested,
        "Requires scripts/verify-ax.sh with a built synthetic editor helper and Accessibility trust"
    )
)
@MainActor
struct ExternalEditorTests {
    @Test("Separate synthetic editor receives real AX notifications and an AX write, with echo suppression")
    func crossProcessAXNotificationAndWrite() async throws {
        let fixturePath = try AXHarnessEnvironment.requireFixturePath()
        let original = "Wczoraj poszłem do sklepu i kupilem kawe."
        let suggested = "Wczoraj poszedłem do sklepu i kupiłem kawę."
        let server = LoopbackMockOpenRouter { request in
            let user = requestUserText(request)
            if user.contains("Wczoraj poszłem do sklepu i kupilem kawe.") {
                return .chatCompletion(
                    content: suggestionJSON(
                        suggested,
                        "Poprawiono formy czasowników oraz diakrytyki.",
                        "inflection"
                    )
                )
            }
            return .chatCompletion(content: suggestionJSON(user, "Bez zmian.", "style"))
        }
        try await server.start()
        defer { server.stop() }

        let editor = try await SyntheticEditorFixture.launch(fixturePath: fixturePath)
        defer { editor.shutdown() }
        let initialState = try await editor.state()
        let testPID = Int(getpid())
        #expect(Int(editor.pid) != testPID)
        #expect(initialState.pid == Int(editor.pid))
        #expect(initialState.bundleID == AXHarnessEnvironment.expectedBundleID)
        #expect(initialState.bindHost == "127.0.0.1")
        #expect(initialState.bindPort == editor.bindPort)
        #expect(!initialState.isActive)
        #expect(initialState.frontmostPID != Int(editor.pid))

        let harness = try makeHarness(server: server, editor: editor)
        defer { harness.watcher.stop() }

        try await editor.setText(field: "a", text: original, selection: NSRange(location: 8, length: 0))
        let gotSnapshot = await pumpUntil {
            harness.recorder.snapshots.contains { $0.text == original }
        }
        #expect(gotSnapshot)
        let snapshot = try #require(harness.recorder.snapshots.last { $0.text == original })
        #expect(snapshot.fieldID.hasPrefix("\(editor.pid):"))
        #expect(snapshot.appBundleID == AXHarnessEnvironment.expectedBundleID)
        #expect(snapshot.selection == NSRange(location: 8, length: 0))

        // Typing alone must never upload in the background.
        await pumpBriefly(0.4)
        let requestsAfterTyping = server.requests.count
        #expect(requestsAfterTyping == 0)
        #expect(harness.coordinator.phase == .idle)

        // Explicit on-demand trigger reads the live focused field and sends exactly one request.
        harness.coordinator.triggerCheck()
        #expect(harness.coordinator.phase == .checking)
        let gotSuggestion = await pumpUntil {
            harness.coordinator.phase.suggestion != nil
        }
        #expect(gotSuggestion)
        let suggestion = try #require(harness.coordinator.currentSuggestion)
        #expect(suggestion.original == original)
        #expect(suggestion.suggested == suggested)
        #expect(server.requests.count == 1)
        let request = try #require(server.requests.first)
        #expect(request.method == "POST")
        #expect(request.path == "/api/v1/chat/completions")
        #expect(requestUserText(request).contains(original))

        harness.coordinator.acceptSuggestion()
        #expect(harness.coordinator.phase == .idle)
        let applied = try #require(harness.recorder.applied.last)
        #expect(applied.newText == suggested)
        #expect(applied.selection == NSRange(location: 10, length: 0))

        await pumpBriefly(0.05)
        let finalState = try await editor.state()
        #expect(finalState.fields["a"]?.text == suggested)
        #expect(finalState.fields["a"]?.selection == NSRange(location: 10, length: 0))
        #expect(finalState.focusedField == "a")
        #expect(!finalState.isActive)
        #expect(finalState.frontmostPID != Int(editor.pid))

        // The AX value-change echo from the write must not trigger another upload.
        await pumpBriefly(0.3)
        #expect(server.requests.count == 1)
        #expect(harness.coordinator.phase == .idle)
        let historyRecords = try harness.history.fetchCorrections()
        #expect(historyRecords.count == 1)
        #expect(historyRecords.first?.original == original)
        #expect(historyRecords.first?.suggestion == suggested)

        try writeEvidence(
            "happy-path",
            payload: [
                "editor_pid": Int(editor.pid),
                "test_pid": testPID,
                "bundle_id": snapshot.appBundleID,
                "field_id": snapshot.fieldID,
                "helper_control": "127.0.0.1:\(editor.bindPort)",
                "requests_after_typing": requestsAfterTyping,
                "server_requests": server.requests.count,
                "echo_no_reupload": server.requests.count == 1,
                "applied_text": applied.newText,
                "applied_selection": [applied.selection.location, applied.selection.length],
                "helper_text_after": finalState.fields["a"]?.text ?? "",
                "helper_selection_after": [
                    finalState.fields["a"]?.selection.location ?? -1,
                    finalState.fields["a"]?.selection.length ?? -1,
                ],
                "history_records": historyRecords.count,
                "helper_is_active": finalState.isActive,
            ]
        )
    }

    @Test("Stale focus after a suggestion refuses to write either synthetic editor field")
    func staleFocusRefusesWrite() async throws {
        let fixturePath = try AXHarnessEnvironment.requireFixturePath()
        let original = "Wczoraj poszłem do sklepu."
        let server = LoopbackMockOpenRouter { request in
            let user = requestUserText(request)
            if user.contains("Wczoraj poszłem do sklepu.") {
                return .chatCompletion(
                    content: suggestionJSON(
                        "Wczoraj poszedłem do sklepu.",
                        "Poprawiono formę czasu przeszłego.",
                        "inflection"
                    )
                )
            }
            return .chatCompletion(content: suggestionJSON(user, "Bez zmian.", "style"))
        }
        try await server.start()
        defer { server.stop() }

        let editor = try await SyntheticEditorFixture.launch(fixturePath: fixturePath)
        defer { editor.shutdown() }
        let harness = try makeHarness(server: server, editor: editor)
        defer { harness.watcher.stop() }

        try await editor.setText(
            field: "a",
            text: original,
            selection: NSRange(location: (original as NSString).length, length: 0)
        )
        await pumpBriefly(0.3)
        #expect(server.requests.isEmpty)

        harness.coordinator.triggerCheck()
        let gotSuggestion = await pumpUntil {
            harness.coordinator.phase.suggestion != nil
        }
        #expect(gotSuggestion)
        #expect(harness.coordinator.currentSuggestion?.original == original)
        #expect(server.requests.count == 1)

        try await editor.focus(field: "b")
        let focusState = try await editor.state()
        #expect(focusState.focusedField == "b")
        await pumpBriefly(0.2)

        harness.coordinator.acceptSuggestion()
        await pumpBriefly(0.15)

        let finalState = try await editor.state()
        #expect(finalState.focusedField == "b")
        #expect(finalState.fields["a"]?.text == original)
        #expect(finalState.fields["b"]?.text == "")
        #expect(harness.coordinator.currentSuggestion == nil)
        #expect(harness.recorder.applied.isEmpty)
        #expect(server.requests.count == 1)
        #expect(try harness.history.fetchCorrections().isEmpty)

        try writeEvidence(
            "stale-focus",
            payload: [
                "editor_pid": Int(editor.pid),
                "test_pid": Int(getpid()),
                "field_a_after": finalState.fields["a"]?.text ?? "",
                "field_b_after": finalState.fields["b"]?.text ?? "",
                "focused_field_after": finalState.focusedField ?? "",
                "server_requests": server.requests.count,
                "history_records": 0,
                "applied_count": harness.recorder.applied.count,
                "helper_is_active": finalState.isActive,
            ]
        )
    }

    @Test("Pre-existing field text is not uploaded on attach; a later edit is uploaded once")
    func existingFieldContentIsNotUploaded() async throws {
        let fixturePath = try AXHarnessEnvironment.requireFixturePath()
        let original = "Wczoraj poszłem do sklepu."
        let edited = "Wczoraj poszłem do sklepu i kupilem kawe."
        let suggested = "Wczoraj poszedłem do sklepu i kupiłem kawę."
        let server = LoopbackMockOpenRouter { request in
            let user = requestUserText(request)
            if user.contains("Wczoraj poszłem do sklepu i kupilem kawe.") {
                return .chatCompletion(
                    content: suggestionJSON(suggested, "Poprawiono formy i diakrytyki.", "inflection")
                )
            }
            return .chatCompletion(content: suggestionJSON(user, "Bez zmian.", "style"))
        }
        try await server.start()
        defer { server.stop() }

        let editor = try await SyntheticEditorFixture.launch(
            fixturePath: fixturePath,
            initialA: original,
            focus: "a"
        )
        defer { editor.shutdown() }
        let initialState = try await editor.state()
        #expect(initialState.fields["a"]?.text == original)
        #expect(initialState.focusedField == "a")

        let harness = try makeHarness(server: server, editor: editor)
        defer { harness.watcher.stop() }

        await pumpBriefly(0.4)
        try #require(
            server.requests.isEmpty,
            "Pre-existing field text must not be uploaded when the watcher attaches or focuses the field."
        )
        try #require(harness.coordinator.phase == .idle)
        #expect(harness.coordinator.currentSuggestion == nil)

        try await editor.setText(
            field: "a",
            text: edited,
            selection: NSRange(location: (edited as NSString).length, length: 0)
        )
        await pumpBriefly(0.4)
        try #require(
            server.requests.isEmpty,
            "Typing in the synthetic editor must not trigger a background upload."
        )
        try #require(harness.coordinator.phase == .idle)
        let requestsBeforeTrigger = server.requests.count

        harness.coordinator.triggerCheck()
        #expect(harness.coordinator.phase == .checking)
        let gotSuggestion = await pumpUntil {
            server.requests.count == 1 && harness.coordinator.currentSuggestion != nil
        }
        #expect(gotSuggestion)
        let suggestion = try #require(harness.coordinator.currentSuggestion)
        #expect(suggestion.original == edited)
        #expect(suggestion.suggested == suggested)
        #expect(server.requests.count == 1)
        let finalState = try await editor.state()
        #expect(finalState.fields["a"]?.text == edited)
        #expect(!finalState.isActive)

        try writeEvidence(
            "existing-field",
            payload: [
                "editor_pid": Int(editor.pid),
                "test_pid": Int(getpid()),
                "initial_text": original,
                "requests_before_edit": 0,
                "requests_after_typing": requestsBeforeTrigger,
                "requests_after_trigger": server.requests.count,
                "edited_text": finalState.fields["a"]?.text ?? "",
                "suggestion_original": suggestion.original,
                "helper_is_active": finalState.isActive,
            ]
        )
    }

    @Test("Typing stays silent; real Control+Shift+Space triggers on-demand check, shows card, and Tab applies")
    func onDemandHotKeyTriggersCheckAndTabAppliesEnglishSuggestion() async throws {
        let fixturePath = try AXHarnessEnvironment.requireFixturePath()
        let _ = NSApplication.shared
        let original = "my nama is maksym"
        let suggested = "My name is Maksym."
        let server = LoopbackMockOpenRouter { request in
            let user = requestUserText(request)
            if user.contains("my nama is maksym") {
                return .chatCompletion(
                    content: suggestionJSON(
                        suggested,
                        "Capitalize the sentence and proper noun, fix the spelling of name, and add a period.",
                        "spelling"
                    )
                )
            }
            return .chatCompletion(content: suggestionJSON(user, "No changes.", "style"))
        }
        try await server.start()
        defer { server.stop() }

        let editor = try await SyntheticEditorFixture.launch(fixturePath: fixturePath)
        defer { editor.shutdown() }
        let harness = try makeHarness(server: server, editor: editor)
        defer { harness.watcher.stop() }

        let cardController = SuggestionCardController(presentsWindows: false)
        var triggeredByHotkey = false
        var appliedByHotkey = false
        let keyMonitor = SuggestionKeyMonitor(
            cardVisibleProvider: { cardController.isVisible },
            phaseProvider: { harness.coordinator.phase },
            canApplyProvider: { harness.coordinator.canApply },
            actionHandler: { action in
                switch action {
                case .triggerCheck:
                    triggeredByHotkey = true
                    harness.coordinator.triggerCheck()
                case .apply:
                    appliedByHotkey = true
                    harness.coordinator.acceptSuggestion()
                case .dismiss:
                    harness.coordinator.dismiss()
                case .ignore:
                    break
                }
            }
        )
        defer { keyMonitor.stop() }
        keyMonitor.start()
        #expect(keyMonitor.isMonitoring)

        let syncMonitor: @MainActor () -> Void = { keyMonitor.start() }
        cardController.onVisibilityChange = { _ in syncMonitor() }
        harness.coordinator.onStateChange = { phase in
            harness.recorder.phases.append(phase)
            cardController.update(phase: phase, coordinator: harness.coordinator, anchor: nil)
            syncMonitor()
        }

        try await editor.setText(
            field: "a",
            text: original,
            selection: NSRange(location: (original as NSString).length, length: 0)
        )
        let gotSnapshot = await pumpUntil {
            harness.recorder.snapshots.contains { $0.text == original }
        }
        #expect(gotSnapshot)
        await pumpBriefly(0.4)
        #expect(server.requests.isEmpty)
        #expect(harness.coordinator.phase == .idle)
        #expect(!cardController.isVisible)

        try postGlobalKey(virtualKey: CGKeyCode(kVK_Space), flags: [.maskControl, .maskShift])
        let checkingAppeared = await pumpEventsUntil {
            triggeredByHotkey && cardController.isVisible && harness.recorder.phases.contains(.checking)
        }
        #expect(checkingAppeared)
        let stateAfterTrigger = try await editor.state()
        #expect(stateAfterTrigger.fields["a"]?.text == original)

        let gotSuggestion = await pumpEventsUntil {
            harness.coordinator.phase.suggestion != nil
        }
        #expect(gotSuggestion)
        let cardVisibleWhileSuggesting = cardController.isVisible
        #expect(cardVisibleWhileSuggesting)
        #expect(harness.coordinator.currentSuggestion?.original == original)
        #expect(server.requests.count == 1)
        let stateWhileSuggesting = try await editor.state()
        #expect(stateWhileSuggesting.fields["a"]?.text == original)

        try postGlobalKey(virtualKey: CGKeyCode(SuggestionKeyRouter.tabKeyCode))
        let applied = await pumpEventsUntil {
            harness.coordinator.phase == .idle
        }
        #expect(applied)
        #expect(appliedByHotkey)
        #expect(!cardController.isVisible)
        #expect(keyMonitor.isMonitoring)

        await pumpBriefly(0.05)
        let finalState = try await editor.state()
        #expect(finalState.fields["a"]?.text == suggested)
        #expect(server.requests.count == 1)

        try writeEvidence(
            "on-demand-trigger",
            payload: [
                "editor_pid": Int(editor.pid),
                "test_pid": Int(getpid()),
                "original": original,
                "requests_after_typing": 0,
                "text_after_trigger": stateAfterTrigger.fields["a"]?.text ?? "",
                "text_after_tab": finalState.fields["a"]?.text ?? "",
                "triggered_by_hotkey": triggeredByHotkey,
                "applied_by_hotkey": appliedByHotkey,
                "checking_phase_observed": harness.recorder.phases.contains(.checking),
                "card_visible_while_suggesting": cardVisibleWhileSuggesting,
                "server_requests": server.requests.count,
                "helper_is_active": finalState.isActive,
            ]
        )
    }
}
