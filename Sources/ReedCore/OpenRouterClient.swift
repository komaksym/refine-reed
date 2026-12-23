import Foundation

public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

public final class URLSessionTransport: HTTPTransport, @unchecked Sendable {
    private let timeout: TimeInterval
    private let lock = NSLock()
    private var session: URLSession?

    public init(session: URLSession) {
        self.timeout = 20
        self.session = session
    }

    public init(timeout: TimeInterval = 20) {
        self.timeout = timeout
        self.session = nil
    }

    public static func makeSession(timeout: TimeInterval = 20) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout + 5
        configuration.waitsForConnectivity = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration)
    }

    private func currentSession() -> URLSession {
        lock.lock()
        defer { lock.unlock() }
        if let session {
            return session
        }
        let created = Self.makeSession(timeout: timeout)
        session = created
        return created
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await currentSession().data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw WatcherError.invalidResponse("OpenRouter returned a non-HTTP response.")
        }
        return (data, http)
    }
}

public protocol SuggestionCompleting: Sendable {
    func suggest(config: AppConfig, apiKey: String, text: String) async throws -> SuggestionPayload?
}

public struct OpenRouterClient: SuggestionCompleting, Sendable {
    public static let defaultEndpoint = URL(string: "https://openrouter.ai/api/v1/chat/completions")!

    private let transport: any HTTPTransport
    private let endpoint: URL

    public init(
        transport: any HTTPTransport = URLSessionTransport(),
        endpoint: URL = OpenRouterClient.defaultEndpoint
    ) {
        self.transport = transport
        self.endpoint = endpoint
    }

    private struct CompletionRequest: Encodable {
        let model: String
        let messages: [ChatMessage]
        let temperature: Double
        let maxTokens: Int
        let stream: Bool

        enum CodingKeys: String, CodingKey {
            case model, messages, temperature, stream
            case maxTokens = "max_tokens"
        }
    }

    private struct CompletionResponse: Decodable {
        struct Choice: Decodable {
            let message: ChatMessage
        }

        let choices: [Choice]
    }

    public func suggest(
        config: AppConfig,
        apiKey: String,
        text: String
    ) async throws -> SuggestionPayload? {
        let model = config.normalizedModelID
        guard !model.isEmpty else {
            throw WatcherError.invalidConfiguration("Model ID is empty. Add an OpenRouter model ID in Settings.")
        }
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else { throw WatcherError.missingAPIKey }

        let payload = CompletionRequest(
            model: model,
            messages: PromptBuilder.messages(config: config, text: text),
            temperature: 0.1,
            maxTokens: 900,
            stream: false
        )

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
        request.setValue("Refine Reed", forHTTPHeaderField: "X-Title")
        request.httpBody = try JSONEncoder().encode(payload)

        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await transport.send(request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError {
            if error.code == .cancelled { throw CancellationError() }
            if error.code == .timedOut { throw WatcherError.timeout }
            throw WatcherError.network(error.localizedDescription)
        } catch let error as WatcherError {
            throw error
        } catch {
            throw WatcherError.network("Network request failed.")
        }

        guard (200..<300).contains(response.statusCode) else {
            let message = Self.sanitizedErrorMessage(from: data, apiKey: trimmedKey)
            if response.statusCode == 429 {
                let retryAfter = response.value(forHTTPHeaderField: "Retry-After").flatMap(Int.init)
                throw WatcherError.rateLimited(retryAfter: retryAfter)
            }
            throw WatcherError.http(status: response.statusCode, message: message)
        }

        let decoded: CompletionResponse
        do {
            decoded = try JSONDecoder().decode(CompletionResponse.self, from: data)
        } catch {
            throw WatcherError.invalidResponse("OpenRouter returned an unexpected envelope.")
        }
        guard let content = decoded.choices.first?.message.content else {
            throw WatcherError.invalidResponse("OpenRouter returned no choices.")
        }
        return try SuggestionPayloadParser.parse(content, original: text)
    }

    private static func sanitizedErrorMessage(from data: Data, apiKey: String) -> String {
        var message = ""
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let error = object["error"] as? [String: Any],
            let raw = error["message"] as? String
        {
            message = raw
        } else if let raw = String(data: data, encoding: .utf8) {
            message = raw
        }
        message = message.replacingOccurrences(of: apiKey, with: "[redacted]")
        message =
            message
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if message.count > 180 {
            message = String(message.prefix(180)) + "…"
        }
        return message
    }
}
