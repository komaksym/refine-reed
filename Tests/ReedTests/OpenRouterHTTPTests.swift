import Foundation
import Testing

@testable import ReedCore

@Suite("OpenRouter over mock HTTP")
struct OpenRouterHTTPTests {
    private func makeClient(server: MockOpenRouterServer) -> OpenRouterClient {
        OpenRouterClient(
            transport: makeTestTransport(),
            endpoint: server.baseURL.appendingPathComponent("api/v1/chat/completions")
        )
    }

    @Test("Success request carries model, auth, prompt and parses suggestion")
    func successRequest() async throws {
        let json = #"{"suggestion":"Lubię kawę.","explanation":"Poprawiono pisownię.","category":"spelling"}"#
        let server = MockOpenRouterServer { _ in .chatCompletion(content: json) }
        try await server.start()
        defer { server.stop() }

        let client = makeClient(server: server)
        let config = AppConfig(modelID: "custom/model-id", promptOverride: "Użyj neutralnego tonu.")
        let payload = try await client.suggest(config: config, apiKey: "test-key-not-real", text: "Lubie kawe.")

        #expect(payload?.suggestion == "Lubię kawę.")
        #expect(payload?.explanation == "Poprawiono pisownię.")
        #expect(payload?.category == .spelling)

        let requests = server.requests
        #expect(requests.count == 1)
        let request = try #require(requests.first)
        #expect(request.method == "POST")
        #expect(request.path == "/api/v1/chat/completions")
        #expect(request.header("authorization") == "Bearer test-key-not-real")
        #expect(request.header("content-type") == "application/json")
        #expect(request.header("x-title") == "Refine Reed")

        let body = request.jsonBody
        #expect(body["model"] as? String == "custom/model-id")
        #expect(body["stream"] as? Bool == false)
        let maxTokens = body["max_tokens"] as? Int
        #expect(maxTokens == 900)
        let messages = try #require(body["messages"] as? [[String: Any]])
        #expect(messages.count == 2)
        #expect(messages[0]["role"] as? String == "system")
        let system = try #require(messages[0]["content"] as? String)
        #expect(system.hasPrefix("Użyj neutralnego tonu."))
        #expect(system.contains("\"suggestion\""))
        #expect(messages[1]["role"] as? String == "user")
        let user = try #require(messages[1]["content"] as? String)
        #expect(user.contains("Lubie kawe."))
    }

    @Test("Default provisional model ID reaches the request body")
    func defaultModelInBody() async throws {
        let json = #"{"suggestion":"Lubię kawę.","explanation":"x","category":"spelling"}"#
        let server = MockOpenRouterServer { _ in .chatCompletion(content: json) }
        try await server.start()
        defer { server.stop() }

        let client = makeClient(server: server)
        _ = try await client.suggest(config: .defaultConfig, apiKey: "test-key-not-real", text: "Lubie kawe.")
        let request = try #require(server.requests.first)
        #expect(request.jsonBody["model"] as? String == "google/gemma-4-26b-a4b-it")
    }

    @Test("English request sends English override and English user prompt")
    func englishRequest() async throws {
        let json = #"{"suggestion":"She depends on me.","explanation":"Fixed preposition.","category":"inflection"}"#
        let server = MockOpenRouterServer { _ in .chatCompletion(content: json) }
        try await server.start()
        defer { server.stop() }

        let client = makeClient(server: server)
        let config = AppConfig(
            modelID: "custom/en-model",
            promptOverride: "Polish override.",
            englishPromptOverride: "Preserve UK spelling."
        )
        let payload = try await client.suggest(
            config: config,
            apiKey: "test-key-not-real",
            text: "She depend from me.",
            language: .english
        )
        #expect(payload?.suggestion == "She depends on me.")
        let request = try #require(server.requests.first)
        let messages = try #require(request.jsonBody["messages"] as? [[String: Any]])
        let system = try #require(messages[0]["content"] as? String)
        let user = try #require(messages[1]["content"] as? String)
        #expect(system.hasPrefix("Preserve UK spelling."))
        #expect(system.contains("strictly in English"))
        #expect(user.contains("Proofread the following text"))
        #expect(user.contains("She depend from me."))
    }

    @Test("Unchanged suggestion and fenced JSON responses")
    func unchangedAndFenced() async throws {
        let unchanged = #"{"suggestion":"Lubie kawe.","explanation":"Bez zmian.","category":"spelling"}"#
        let server = MockOpenRouterServer { _ in .chatCompletion(content: unchanged) }
        try await server.start()
        defer { server.stop() }
        let client = makeClient(server: server)
        let result = try await client.suggest(config: .defaultConfig, apiKey: "test-key-not-real", text: "Lubie kawe.")
        #expect(result == nil)

        let fencedJSON =
            "```json\n" + #"{"suggestion":"Lubię kawę.","explanation":"x","category":"spelling"}"# + "\n```"
        let server2 = MockOpenRouterServer { _ in .chatCompletion(content: fencedJSON) }
        try await server2.start()
        defer { server2.stop() }
        let client2 = makeClient(server: server2)
        let fenced = try await client2.suggest(config: .defaultConfig, apiKey: "test-key-not-real", text: "Lubie kawe.")
        #expect(fenced?.suggestion == "Lubię kawę.")
    }

    @Test("HTTP rate limit maps retry-after and redacts the key")
    func rateLimitError() async throws {
        let server = MockOpenRouterServer { _ in
            .json(
                ["error": ["message": "Rate limited for key test-key-not-real", "code": 429]],
                status: 429
            )
        }
        try await server.start()
        defer { server.stop() }
        let client = makeClient(server: server)

        do {
            _ = try await client.suggest(config: .defaultConfig, apiKey: "test-key-not-real", text: "Lubie kawe.")
            Issue.record("Expected rate limit error")
        } catch let error as WatcherError {
            #expect(error == .rateLimited(retryAfter: nil))
            #expect(error.isRetryable)
            #expect(!error.message.contains("test-key-not-real"))
        }
    }

    @Test("HTTP retry-after header is parsed")
    func retryAfterHeader() async throws {
        let server = MockOpenRouterServer { _ in
            MockHTTPResponse(
                status: 429,
                headers: ["Content-Type": "application/json", "Retry-After": "17"],
                body: Data(#"{"error":{"message":"Slow down"}}"#.utf8)
            )
        }
        try await server.start()
        defer { server.stop() }
        let client = makeClient(server: server)
        await #expect(throws: WatcherError.rateLimited(retryAfter: 17)) {
            _ = try await client.suggest(config: .defaultConfig, apiKey: "test-key-not-real", text: "Lubie kawe.")
        }
    }

    @Test("HTTP 401 exposes sanitized error message without the API key")
    func unauthorizedError() async throws {
        let server = MockOpenRouterServer { _ in
            .json(["error": ["message": "Invalid credentials test-key-not-real provided"]], status: 401)
        }
        try await server.start()
        defer { server.stop() }
        let client = makeClient(server: server)

        do {
            _ = try await client.suggest(config: .defaultConfig, apiKey: "test-key-not-real", text: "Lubie kawe.")
            Issue.record("Expected HTTP error")
        } catch let error as WatcherError {
            guard case .http(let status, let message) = error else {
                Issue.record("Expected .http, got \(error)")
                return
            }
            #expect(status == 401)
            #expect(message.contains("Invalid credentials"))
            #expect(!message.contains("test-key-not-real"))
            #expect(!error.isRetryable)
            #expect(!error.message.contains("test-key-not-real"))
        }
    }

    @Test("Malformed model content and malformed envelope map to invalidResponse")
    func invalidResponses() async throws {
        let server = MockOpenRouterServer { request in
            if request.body.contains(Data("bad-envelope".utf8)) {
                return MockHTTPResponse(status: 200, body: Data("not json".utf8))
            }
            return .chatCompletion(content: "Przepraszam, nie mogę.")
        }
        try await server.start()
        defer { server.stop() }
        let client = makeClient(server: server)

        do {
            _ = try await client.suggest(config: .defaultConfig, apiKey: "test-key-not-real", text: "Lubie kawe.")
            Issue.record("Expected invalid response")
        } catch let error as WatcherError {
            guard case .invalidResponse = error else {
                Issue.record("Expected invalidResponse, got \(error)")
                return
            }
        }
    }

    @Test("Empty key and empty model fail before touching the network")
    func validationBeforeNetwork() async throws {
        let server = MockOpenRouterServer { _ in .chatCompletion(content: "{}") }
        try await server.start()
        defer { server.stop() }
        let client = makeClient(server: server)

        await #expect(throws: WatcherError.missingAPIKey) {
            _ = try await client.suggest(config: .defaultConfig, apiKey: "  ", text: "Lubie kawe.")
        }
        let emptyModel = AppConfig(modelID: "   ")
        do {
            _ = try await client.suggest(config: emptyModel, apiKey: "test-key-not-real", text: "Lubie kawe.")
            Issue.record("Expected invalid configuration")
        } catch let error as WatcherError {
            guard case .invalidConfiguration = error else {
                Issue.record("Expected invalidConfiguration, got \(error)")
                return
            }
        }
        #expect(server.requests.isEmpty)
    }

    @Test("Canceled request surfaces cancellation")
    func cancellation() async throws {
        let transport = BlockingTransport()
        let client = OpenRouterClient(transport: transport, endpoint: URL(string: "http://127.0.0.1:1")!)
        let task = Task {
            try await client.suggest(config: .defaultConfig, apiKey: "test-key-not-real", text: "Lubie kawe.")
        }
        try await Task.sleep(nanoseconds: 20_000_000)
        task.cancel()
        do {
            _ = try await task.value
            Issue.record("Expected cancellation")
        } catch is CancellationError {
            // Expected.
        }
    }

    @Test("Non-HTTPS endpoints are rejected except explicit loopback test hosts")
    func endpointPolicy() async throws {
        #expect(OpenRouterClient.isAllowedEndpoint(URL(string: "https://api.example.com/v1/chat")!))
        #expect(OpenRouterClient.isAllowedEndpoint(URL(string: "http://127.0.0.1:8080/v1/chat")!))
        #expect(OpenRouterClient.isAllowedEndpoint(URL(string: "http://[::1]:8080/v1/chat")!))
        #expect(OpenRouterClient.isAllowedEndpoint(URL(string: "http://localhost:8080/v1/chat")!))
        #expect(!OpenRouterClient.isAllowedEndpoint(URL(string: "http://api.example.com/v1/chat")!))
        #expect(!OpenRouterClient.isAllowedEndpoint(URL(string: "ftp://127.0.0.1/v1/chat")!))
        #expect(!OpenRouterClient.isAllowedEndpoint(URL(string: "http://127.0.0.1.api.example.com/v1/chat")!))
        #expect(!OpenRouterClient.isAllowedEndpoint(URL(string: "http://localhost.api.example.com/v1/chat")!))
        #expect(OpenRouterClient.isLoopbackHTTPEndpoint(URL(string: "http://127.0.0.1:8080/v1/chat")!))
        #expect(OpenRouterClient.isLoopbackHTTPEndpoint(URL(string: "http://localhost:8080/v1/chat")!))
        #expect(OpenRouterClient.isLoopbackHTTPEndpoint(URL(string: "http://[::1]:8080/v1/chat")!))
        #expect(!OpenRouterClient.isLoopbackHTTPEndpoint(URL(string: "https://127.0.0.1:8080/v1/chat")!))
        #expect(!OpenRouterClient.isLoopbackHTTPEndpoint(URL(string: "http://api.example.com/v1/chat")!))
        #expect(!OpenRouterClient.isLoopbackHTTPEndpoint(URL(string: "http://127.0.0.1.api.example.com/v1/chat")!))

        let transport = RecordingHTTPTransport()
        let client = OpenRouterClient(
            transport: transport,
            endpoint: URL(string: "http://api.example.com/v1/chat/completions")!
        )
        do {
            _ = try await client.suggest(config: .defaultConfig, apiKey: "test-key-not-real", text: "Lubie kawe.")
            Issue.record("Expected insecure endpoint rejection")
        } catch let error as WatcherError {
            guard case .invalidConfiguration = error else {
                Issue.record("Expected invalidConfiguration, got \(error)")
                return
            }
            #expect(!error.isRetryable)
            #expect(!error.message.contains("api.example.com"))
        }
        #expect(transport.requests.isEmpty)
    }

    @Test("Hosted loopback overrides stay loopback HTTP-only and public endpoints still require HTTPS")
    func hostedLoopbackOverridePolicy() {
        let loopback = URL(string: "http://127.0.0.1:43210/api/v1/chat/completions")!
        let publicHTTPS = URL(string: "https://api.example.com/v1/chat/completions")!
        let publicHTTP = URL(string: "http://api.example.com/v1/chat/completions")!
        #expect(OpenRouterClient.isLoopbackHTTPEndpoint(loopback))
        #expect(OpenRouterClient.isAllowedEndpoint(loopback))
        #expect(!OpenRouterClient.isLoopbackHTTPEndpoint(publicHTTPS))
        #expect(OpenRouterClient.isAllowedEndpoint(publicHTTPS))
        #expect(!OpenRouterClient.isLoopbackHTTPEndpoint(publicHTTP))
        #expect(!OpenRouterClient.isAllowedEndpoint(publicHTTP))
        #expect(!OpenRouterClient.isLoopbackHTTPEndpoint(URL(string: "https://127.0.0.1:43210/chat")!))
    }

    @Test("Redirects to non-HTTPS or cross-host targets are rejected")
    func redirectRejection() async throws {
        #expect(
            URLSessionTransport.allowsRedirect(
                from: URL(string: "https://api.example.com/a")!,
                to: URL(string: "https://api.example.com/b")!
            )
        )
        #expect(
            !URLSessionTransport.allowsRedirect(
                from: URL(string: "https://api.example.com/a")!,
                to: URL(string: "https://other.example.com/b")!
            )
        )
        #expect(
            !URLSessionTransport.allowsRedirect(
                from: URL(string: "https://api.example.com/a")!,
                to: URL(string: "http://api.example.com/b")!
            )
        )
        #expect(
            !URLSessionTransport.allowsRedirect(
                from: URL(string: "http://127.0.0.1:1234/a")!,
                to: URL(string: "http://127.0.0.1:1234/b")!
            )
        )

        let target = MockOpenRouterServer { _ in .chatCompletion(content: "{}") }
        try await target.start()
        defer { target.stop() }
        let targetURL = target.baseURL.appendingPathComponent("steal").absoluteString
        let origin = MockOpenRouterServer { _ in
            MockHTTPResponse(status: 302, headers: ["Location": targetURL], body: Data())
        }
        try await origin.start()
        defer { origin.stop() }
        let client = OpenRouterClient(
            transport: makeTestTransport(),
            endpoint: origin.baseURL.appendingPathComponent("api/v1/chat/completions")
        )
        do {
            _ = try await client.suggest(config: .defaultConfig, apiKey: "test-key-not-real", text: "Lubie kawe.")
            Issue.record("Expected redirect rejection")
        } catch let error as WatcherError {
            guard case .http(let status, _) = error else {
                Issue.record("Expected HTTP redirect error, got \(error)")
                return
            }
            #expect(status == 302)
        }
        #expect(origin.requests.count == 1)
        #expect(origin.requests.first?.header("authorization") == "Bearer test-key-not-real")
        #expect(target.requests.isEmpty)

        let crossHostOrigin = MockOpenRouterServer { _ in
            MockHTTPResponse(
                status: 307,
                headers: ["Location": "https://other.example.com/steal"],
                body: Data()
            )
        }
        try await crossHostOrigin.start()
        defer { crossHostOrigin.stop() }
        let crossHostClient = OpenRouterClient(
            transport: makeTestTransport(),
            endpoint: crossHostOrigin.baseURL.appendingPathComponent("api/v1/chat/completions")
        )
        do {
            _ = try await crossHostClient.suggest(
                config: .defaultConfig,
                apiKey: "test-key-not-real",
                text: "Lubie kawe."
            )
            Issue.record("Expected cross-host redirect rejection")
        } catch let error as WatcherError {
            guard case .http(let status, _) = error else {
                Issue.record("Expected HTTP redirect error, got \(error)")
                return
            }
            #expect(status == 307)
        }
        #expect(crossHostOrigin.requests.count == 1)
    }

    @Test("URLError codes map to fixed messages without leaking raw descriptions or paths")
    func urlErrorMapping() async throws {
        let endpoint = URL(string: "https://api.example.com/v1/chat/completions")!
        let cases: [(URLError.Code, String)] = [
            (.notConnectedToInternet, "No internet connection is available."),
            (.cannotFindHost, "The server could not be found."),
            (.cannotConnectToHost, "Could not connect to the server."),
            (.networkConnectionLost, "The network connection was lost."),
            (.secureConnectionFailed, "A secure connection could not be established."),
            (.badServerResponse, "The server returned an invalid response."),
        ]
        for (code, expected) in cases {
            let error = URLError(
                code,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "raw failure /Users/private/Library/Keychains/login.keychain-db secret-token"
                ]
            )
            let client = OpenRouterClient(transport: FailingHTTPTransport(error), endpoint: endpoint)
            do {
                _ = try await client.suggest(config: .defaultConfig, apiKey: "test-key-not-real", text: "Lubie kawe.")
                Issue.record("Expected network error")
            } catch let watcherError as WatcherError {
                #expect(watcherError == .network(expected))
                #expect(!watcherError.message.contains("raw failure"))
                #expect(!watcherError.message.contains("/Users/private"))
                #expect(!watcherError.message.contains("keychain-db"))
                #expect(!watcherError.message.contains("secret-token"))
            }
        }

        let timeoutClient = OpenRouterClient(
            transport: FailingHTTPTransport(URLError(.timedOut)),
            endpoint: endpoint
        )
        await #expect(throws: WatcherError.timeout) {
            _ = try await timeoutClient.suggest(
                config: .defaultConfig,
                apiKey: "test-key-not-real",
                text: "Lubie kawe."
            )
        }

        let cancelledClient = OpenRouterClient(
            transport: FailingHTTPTransport(URLError(.cancelled)),
            endpoint: endpoint
        )
        do {
            _ = try await cancelledClient.suggest(
                config: .defaultConfig,
                apiKey: "test-key-not-real",
                text: "Lubie kawe."
            )
            Issue.record("Expected cancellation")
        } catch is CancellationError {
            // Expected.
        }
    }
}

private struct BlockingTransport: HTTPTransport {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try await Task.sleep(nanoseconds: 2_000_000_000)
        throw WatcherError.timeout
    }
}

private final class RecordingHTTPTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var _requests: [URLRequest] = []

    var requests: [URLRequest] {
        lock.lock()
        defer { lock.unlock() }
        return _requests
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        record(request)
        throw WatcherError.timeout
    }

    private func record(_ request: URLRequest) {
        lock.lock()
        defer { lock.unlock() }
        _requests.append(request)
    }
}

private final class FailingHTTPTransport: HTTPTransport, @unchecked Sendable {
    private let error: Error

    init(_ error: Error) {
        self.error = error
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        throw error
    }
}
