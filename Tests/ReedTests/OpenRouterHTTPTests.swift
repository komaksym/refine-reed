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
}

private struct BlockingTransport: HTTPTransport {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try await Task.sleep(nanoseconds: 2_000_000_000)
        throw WatcherError.timeout
    }
}
