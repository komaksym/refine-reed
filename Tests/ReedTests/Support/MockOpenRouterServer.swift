import Foundation
import Network
import ReedCore

struct MockHTTPRequest: @unchecked Sendable {
    let method: String
    let path: String
    let headers: [String: String]
    let body: Data

    var jsonBody: [String: Any] {
        (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
    }

    func header(_ name: String) -> String? {
        headers[name.lowercased()]
    }
}

struct MockHTTPResponse: Sendable {
    let status: Int
    let headers: [String: String]
    let body: Data

    init(status: Int = 200, headers: [String: String] = ["Content-Type": "application/json"], body: Data = Data()) {
        self.status = status
        self.headers = headers
        self.body = body
    }

    static func json(_ object: Any, status: Int = 200) -> MockHTTPResponse {
        let data = (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
        return MockHTTPResponse(status: status, headers: ["Content-Type": "application/json"], body: data)
    }

    static func chatCompletion(
        content: String,
        status: Int = 200,
        extraHeaders: [String: String] = [:]
    ) -> MockHTTPResponse {
        var headers = ["Content-Type": "application/json"]
        for (key, value) in extraHeaders { headers[key] = value }
        let object: [String: Any] = [
            "id": "chatcmpl-test",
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
        return MockHTTPResponse(
            status: status, headers: headers, body: (try? JSONSerialization.data(withJSONObject: object)) ?? Data())
    }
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

/// Tiny local HTTP server so OpenRouter contract tests hit real sockets on loopback.
final class MockOpenRouterServer: @unchecked Sendable {
    let handler: @Sendable (MockHTTPRequest) -> MockHTTPResponse
    private let queue = DispatchQueue(label: "ReedTests.MockOpenRouterServer")
    private let handlerQueue = DispatchQueue(label: "ReedTests.MockOpenRouterServer.handler", attributes: .concurrent)

    private let lock = NSLock()
    private var listener: NWListener?
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    private var _requests: [MockHTTPRequest] = []
    private var _port: UInt16 = 0

    init(handler: @escaping @Sendable (MockHTTPRequest) -> MockHTTPResponse) {
        self.handler = handler
    }

    var requests: [MockHTTPRequest] {
        lock.lock()
        defer { lock.unlock() }
        return _requests
    }

    var port: UInt16 {
        lock.lock()
        defer { lock.unlock() }
        return _port
    }

    var baseURL: URL {
        URL(string: "http://127.0.0.1:\(port)")!
    }

    func start() async throws {
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.requiredInterfaceType = .loopback
        let newListener = try NWListener(using: parameters, on: .any)
        listener = newListener
        let once = ResumeOnce()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            newListener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    once.run {
                        self?.lock.lock()
                        self?._port = newListener.port?.rawValue ?? 0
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
        _requests.append(request)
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
                })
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

func makeTestTransport(timeout: TimeInterval = 5) -> URLSessionTransport {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.timeoutIntervalForRequest = timeout
    configuration.timeoutIntervalForResource = timeout + 2
    configuration.connectionProxyDictionary = [:]
    configuration.urlCache = nil
    configuration.httpShouldSetCookies = false
    configuration.httpCookieAcceptPolicy = .never
    return URLSessionTransport(timeout: timeout, configuration: configuration)
}
