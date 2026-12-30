import Foundation

public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

final class RedirectPolicyDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        let originalURL = task.originalRequest?.url ?? response.url
        guard let originalURL,
            let targetURL = request.url,
            URLSessionTransport.allowsRedirect(from: originalURL, to: targetURL)
        else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }
}

public final class URLSessionTransport: HTTPTransport, @unchecked Sendable {
    private let timeout: TimeInterval
    private let configuration: URLSessionConfiguration?
    private let redirectDelegate = RedirectPolicyDelegate()
    private let lock = NSLock()
    private var session: URLSession?

    public init(session: URLSession) {
        self.timeout = session.configuration.timeoutIntervalForRequest
        self.configuration = session.configuration.copy() as? URLSessionConfiguration
        self.session = nil
    }

    public init(timeout: TimeInterval = 20, configuration: URLSessionConfiguration? = nil) {
        self.timeout = timeout
        self.configuration = configuration
        self.session = nil
    }

    public static func makeSession(timeout: TimeInterval = 20) -> URLSession {
        let configuration = makeConfiguration(timeout: timeout)
        return URLSession(
            configuration: configuration,
            delegate: RedirectPolicyDelegate(),
            delegateQueue: nil
        )
    }

    private static func makeConfiguration(timeout: TimeInterval) -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout + 5
        configuration.waitsForConnectivity = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return configuration
    }

    private func currentSession() -> URLSession {
        lock.lock()
        defer { lock.unlock() }
        if let session {
            return session
        }
        let resolvedConfiguration =
            configuration?.copy() as? URLSessionConfiguration ?? Self.makeConfiguration(timeout: timeout)
        let created = URLSession(
            configuration: resolvedConfiguration,
            delegate: redirectDelegate,
            delegateQueue: nil
        )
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

    static func allowsRedirect(from original: URL, to target: URL) -> Bool {
        guard let originalHost = original.host?.lowercased(),
            let targetHost = target.host?.lowercased(),
            !originalHost.isEmpty,
            targetHost == originalHost,
            target.scheme?.lowercased() == "https"
        else {
            return false
        }
        return true
    }
}

public protocol SuggestionCompleting: Sendable {
    func suggest(
        config: AppConfig,
        apiKey: String,
        text: String,
        language: ProofreadingLanguage
    ) async throws -> SuggestionPayload?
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
        text: String,
        language: ProofreadingLanguage = .polish
    ) async throws -> SuggestionPayload? {
        guard Self.isAllowedEndpoint(endpoint) else {
            throw WatcherError.invalidConfiguration("OpenRouter endpoint must use HTTPS.")
        }
        let model = config.normalizedModelID
        guard !model.isEmpty else {
            throw WatcherError.invalidConfiguration("Model ID is empty. Add an OpenRouter model ID in Settings.")
        }
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else { throw WatcherError.missingAPIKey }

        let payload = CompletionRequest(
            model: model,
            messages: PromptBuilder.messages(config: config, text: text, language: language),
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
            throw WatcherError.network(Self.networkMessage(for: error.code))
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
        return try SuggestionPayloadParser.parse(content, original: text, language: language)
    }

    public static let loopbackHosts: Set<String> = [
        "127.0.0.1",
        "::1",
        "[::1]",
        "localhost",
    ]

    public static func isLoopbackHTTPEndpoint(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http",
            let host = url.host?.lowercased(), !host.isEmpty
        else {
            return false
        }
        return loopbackHosts.contains(host)
    }

    public static func isAllowedEndpoint(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), let host = url.host?.lowercased(), !host.isEmpty else {
            return false
        }
        if scheme == "https" { return true }
        return isLoopbackHTTPEndpoint(url)
    }

    static func networkMessage(for code: URLError.Code) -> String {
        switch code {
        case .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff, .callIsActive:
            return "No internet connection is available."
        case .cannotFindHost, .dnsLookupFailed:
            return "The server could not be found."
        case .cannotConnectToHost:
            return "Could not connect to the server."
        case .networkConnectionLost:
            return "The network connection was lost."
        case .secureConnectionFailed,
            .serverCertificateHasBadDate,
            .serverCertificateUntrusted,
            .serverCertificateHasUnknownRoot,
            .serverCertificateNotYetValid,
            .clientCertificateRejected,
            .clientCertificateRequired,
            .appTransportSecurityRequiresSecureConnection:
            return "A secure connection could not be established."
        case .badURL, .unsupportedURL:
            return "The endpoint URL is not valid."
        case .badServerResponse, .cannotParseResponse:
            return "The server returned an invalid response."
        case .userAuthenticationRequired, .userCancelledAuthentication:
            return "The server rejected the request."
        case .resourceUnavailable:
            return "The network resource is unavailable."
        default:
            return "The network request failed."
        }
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
