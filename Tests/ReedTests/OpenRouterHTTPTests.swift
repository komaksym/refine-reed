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
        #expect(request.jsonBody["model"] as? String == "custom/model-id")
        #expect(request.jsonBody["stream"] as? Bool == false)
        #expect(request.jsonBody["max_tokens"] as? Int == 900)
        let messages = try #require(request.jsonBody["messages"] as? [[String: Any]])
        #expect(messages.count == 2)
        #expect(messages[0]["role"] as? String == "system")
        let system = try #require(messages[0]["content"] as? String)
        #expect(system.hasPrefix("Użyj neutralnego tonu."))
        #expect(system.contains("\"suggestion\""))
        let user = try #require(messages[1]["content"] as? String)
        #expect(user.contains("Lubie kawe."))

        _ = try await client.suggest(config: .defaultConfig, apiKey: "test-key-not-real", text: "Lubie kawe.")
        #expect(server.requests.count == 2)
        #expect(server.requests.last?.jsonBody["model"] as? String == "google/gemma-4-26b-a4b-it")
    }

    @Test("English routing, unchanged replies and fenced JSON are handled")
    func englishAndResponseParsing() async throws {
        let englishServer = MockOpenRouterServer { _ in
            .chatCompletion(
                content:
                    #"{"suggestion":"She depends on me.","explanation":"Fixed preposition.","category":"inflection"}"#
            )
        }
        try await englishServer.start()
        defer { englishServer.stop() }
        let englishClient = makeClient(server: englishServer)
        let config = AppConfig(
            modelID: "custom/en-model",
            promptOverride: "Polish override.",
            englishPromptOverride: "Preserve UK spelling."
        )
        let payload = try await englishClient.suggest(
            config: config,
            apiKey: "test-key-not-real",
            text: "She depend from me.",
            language: .english
        )
        #expect(payload?.suggestion == "She depends on me.")
        let request = try #require(englishServer.requests.first)
        let messages = try #require(request.jsonBody["messages"] as? [[String: Any]])
        let system = try #require(messages[0]["content"] as? String)
        #expect(system.hasPrefix("Preserve UK spelling."))
        #expect(system.contains("strictly in English"))
        let user = try #require(messages[1]["content"] as? String)
        #expect(user.contains("Proofread the following text"))
        #expect(user.contains("She depend from me."))

        let unchangedServer = MockOpenRouterServer { _ in
            .chatCompletion(
                content: #"{"suggestion":"Lubie kawe.","explanation":"Bez zmian.","category":"spelling"}"#
            )
        }
        try await unchangedServer.start()
        defer { unchangedServer.stop() }
        let unchanged = try await makeClient(server: unchangedServer).suggest(
            config: .defaultConfig,
            apiKey: "test-key-not-real",
            text: "Lubie kawe."
        )
        #expect(unchanged == nil)

        let fencedServer = MockOpenRouterServer { _ in
            .chatCompletion(
                content:
                    "```json\n"
                    + #"{"suggestion":"Lubię kawę.","explanation":"x","category":"spelling"}"#
                    + "\n```"
            )
        }
        try await fencedServer.start()
        defer { fencedServer.stop() }
        let fenced = try await makeClient(server: fencedServer).suggest(
            config: .defaultConfig,
            apiKey: "test-key-not-real",
            text: "Lubie kawe."
        )
        #expect(fenced?.suggestion == "Lubię kawę.")
    }

    @Test("Rate limit and auth errors stay typed and redact the API key")
    func httpErrorsRedactKey() async throws {
        let rateLimitedServer = MockOpenRouterServer { _ in
            MockHTTPResponse(
                status: 429,
                headers: ["Content-Type": "application/json", "Retry-After": "17"],
                body: Data(#"{"error":{"message":"Slow down for test-key-not-real"}}"#.utf8)
            )
        }
        try await rateLimitedServer.start()
        defer { rateLimitedServer.stop() }
        do {
            _ = try await makeClient(server: rateLimitedServer).suggest(
                config: .defaultConfig,
                apiKey: "test-key-not-real",
                text: "Lubie kawe."
            )
            Issue.record("Expected rate limit error")
        } catch let error as WatcherError {
            #expect(error == .rateLimited(retryAfter: 17))
            #expect(error.isRetryable)
            #expect(!error.message.contains("test-key-not-real"))
        }

        let unauthorizedServer = MockOpenRouterServer { _ in
            .json(
                ["error": ["message": "Invalid credentials test-key-not-real provided"]],
                status: 401
            )
        }
        try await unauthorizedServer.start()
        defer { unauthorizedServer.stop() }
        do {
            _ = try await makeClient(server: unauthorizedServer).suggest(
                config: .defaultConfig,
                apiKey: "test-key-not-real",
                text: "Lubie kawe."
            )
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

    @Test("Malformed responses and empty inputs fail without leaking requests")
    func invalidResponsesAndValidation() async throws {
        let server = MockOpenRouterServer { request in
            if request.body.contains(Data("bad-envelope".utf8)) {
                return MockHTTPResponse(status: 200, body: Data("not json".utf8))
            }
            return .chatCompletion(content: "Przepraszam, nie mogę.")
        }
        try await server.start()
        defer { server.stop() }
        let client = makeClient(server: server)

        for text in ["Lubie kawe.", "bad-envelope"] {
            do {
                _ = try await client.suggest(config: .defaultConfig, apiKey: "test-key-not-real", text: text)
                Issue.record("Expected invalid response for \(text)")
            } catch let error as WatcherError {
                guard case .invalidResponse = error else {
                    Issue.record("Expected invalidResponse, got \(error)")
                    return
                }
            }
        }
        #expect(server.requests.count == 2)

        await #expect(throws: WatcherError.missingAPIKey) {
            _ = try await client.suggest(config: .defaultConfig, apiKey: "  ", text: "Lubie kawe.")
        }
        do {
            _ = try await client.suggest(
                config: AppConfig(modelID: "   "), apiKey: "test-key-not-real", text: "Lubie kawe.")
            Issue.record("Expected invalid configuration")
        } catch let error as WatcherError {
            guard case .invalidConfiguration = error else {
                Issue.record("Expected invalidConfiguration, got \(error)")
                return
            }
        }
        #expect(server.requests.count == 2)
    }

    @Test("Non-HTTPS public endpoints and off-host redirects are rejected")
    func endpointAndRedirectPolicy() async throws {
        #expect(OpenRouterClient.isAllowedEndpoint(URL(string: "https://api.example.com/v1/chat")!))
        #expect(OpenRouterClient.isAllowedEndpoint(URL(string: "http://127.0.0.1:8080/v1/chat")!))
        #expect(OpenRouterClient.isAllowedEndpoint(URL(string: "http://[::1]:8080/v1/chat")!))
        #expect(OpenRouterClient.isAllowedEndpoint(URL(string: "http://localhost:8080/v1/chat")!))
        #expect(!OpenRouterClient.isAllowedEndpoint(URL(string: "http://api.example.com/v1/chat")!))
        #expect(!OpenRouterClient.isAllowedEndpoint(URL(string: "ftp://127.0.0.1/v1/chat")!))
        #expect(!OpenRouterClient.isAllowedEndpoint(URL(string: "http://127.0.0.1.api.example.com/v1/chat")!))
        #expect(!OpenRouterClient.isAllowedEndpoint(URL(string: "http://localhost.api.example.com/v1/chat")!))
        #expect(!OpenRouterClient.isLoopbackHTTPEndpoint(URL(string: "https://127.0.0.1:8080/v1/chat")!))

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

        let recording = RecordingHTTPTransport()
        let insecureClient = OpenRouterClient(
            transport: recording,
            endpoint: URL(string: "http://api.example.com/v1/chat/completions")!
        )
        do {
            _ = try await insecureClient.suggest(
                config: .defaultConfig,
                apiKey: "test-key-not-real",
                text: "Lubie kawe."
            )
            Issue.record("Expected insecure endpoint rejection")
        } catch let error as WatcherError {
            guard case .invalidConfiguration = error else {
                Issue.record("Expected invalidConfiguration, got \(error)")
                return
            }
            #expect(!error.isRetryable)
            #expect(!error.message.contains("api.example.com"))
        }
        #expect(recording.requests.isEmpty)

        let target = MockOpenRouterServer { _ in .chatCompletion(content: "{}") }
        try await target.start()
        defer { target.stop() }
        let targetURL = target.baseURL.appendingPathComponent("steal").absoluteString
        let origin = MockOpenRouterServer { _ in
            MockHTTPResponse(status: 302, headers: ["Location": targetURL], body: Data())
        }
        try await origin.start()
        defer { origin.stop() }
        let redirectClient = OpenRouterClient(
            transport: makeTestTransport(),
            endpoint: origin.baseURL.appendingPathComponent("api/v1/chat/completions")
        )
        do {
            _ = try await redirectClient.suggest(
                config: .defaultConfig,
                apiKey: "test-key-not-real",
                text: "Lubie kawe."
            )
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
    }
}

private final class RecordingHTTPTransport: HTTPTransport, @unchecked Sendable {
    private let queue = DispatchQueue(label: "ReedTests.RecordingHTTPTransport")
    private var _requests: [URLRequest] = []

    var requests: [URLRequest] {
        queue.sync { _requests }
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        queue.sync { _requests.append(request) }
        throw WatcherError.timeout
    }
}
