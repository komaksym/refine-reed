import Foundation
import Testing

@testable import PolishBenchmark
@testable import ReedCore

@Suite("Polish benchmark runner")
struct PolishBenchmarkTests {
    private static let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
    private static let fixturesURL =
        repoRoot
        .appendingPathComponent("Evaluation/fixtures/polish_correction_cases.json")

    private func loadCases() throws -> [FixtureCase] {
        try FixtureSuite.load(from: Self.fixturesURL)
    }

    private func loadExpectedByInput() throws -> [String: String] {
        let data = try Data(contentsOf: Self.fixturesURL)
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let rows = try #require(object["cases"] as? [[String: Any]])
        return Dictionary(
            uniqueKeysWithValues: try rows.map { row in
                let input = try #require(row["input"] as? String)
                let expected = try #require(row["expected"] as? String)
                return (input, expected)
            }
        )
    }

    private func endpoint(for server: MockOpenRouterServer) -> String {
        server.baseURL.appendingPathComponent("api/v1/chat/completions").absoluteString
    }

    @Test("Live mock run uses production gate, prompt and client, then offline scorer")
    func liveMockRunUsesProductionPipeline() async throws {
        let cases = try loadCases()
        let expectedByInput = try loadExpectedByInput()
        let marker = "Popraw poniższy tekst i zwróć wyłącznie JSON zgodny z kontraktem:\n\n"
        let responseContentByUserMessage = Dictionary(
            uniqueKeysWithValues: cases.map { fixture in
                let userMessage = PromptBuilder.messages(
                    config: .defaultConfig,
                    text: fixture.input,
                    language: .polish
                )[1].content
                let expected = expectedByInput[fixture.input] ?? fixture.input
                let data = try! JSONSerialization.data(withJSONObject: [
                    "suggestion": expected,
                    "explanation": "Mock correction.",
                    "category": "style",
                ])
                return (userMessage, String(decoding: data, as: UTF8.self))
            }
        )
        let server = MockOpenRouterServer { request in
            let messages = request.jsonBody["messages"] as? [[String: Any]]
            let userMessage = messages?.last?["content"] as? String
            guard let userMessage, let content = responseContentByUserMessage[userMessage] else {
                return .json(["error": ["message": "unexpected mock request"]], status: 400)
            }
            return .chatCompletion(content: content)
        }
        try await server.start()
        defer { server.stop() }

        let apiKey = "mock-secret-key-not-real"
        let outputsURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("polish-benchmark-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: outputsURL) }

        var output: [String] = []
        var error: [String] = []
        let code = await BenchmarkCLI.run(
            arguments: [
                "--live",
                "--endpoint", endpoint(for: server),
                "--outputs", outputsURL.path,
                "--root", Self.repoRoot.path,
            ],
            environment: ["OPENROUTER_API_KEY": apiKey],
            writeOutput: { output.append($0) },
            writeError: { error.append($0) }
        )
        let outputText = output.joined(separator: "\n")
        let errorText = error.joined(separator: "\n")
        #expect(code == 0, "\(outputText)\n\(errorText)")
        #expect(errorText.isEmpty)
        #expect(server.requests.count == 19)

        let nonExcludedInputs = Set(cases.filter { !$0.excluded }.map(\.input))
        var requestedInputs: [String] = []
        for request in server.requests {
            #expect(request.method == "POST")
            #expect(request.path == "/api/v1/chat/completions")
            #expect(request.header("authorization") == "Bearer \(apiKey)")
            let body = request.jsonBody
            #expect(body["model"] as? String == PromptBuilder.defaultModelID)
            #expect(body["stream"] as? Bool == false)
            let messages = try #require(body["messages"] as? [[String: Any]])
            #expect(messages.count == 2)
            #expect(messages[0]["role"] as? String == "system")
            let system = try #require(messages[0]["content"] as? String)
            let user = try #require(messages[1]["content"] as? String)
            #expect(system == PromptBuilder.systemPrompt(override: "", language: .polish))
            #expect(user.hasPrefix(marker))
            let input = String(user.dropFirst(marker.count))
            requestedInputs.append(input)
            #expect(
                user
                    == PromptBuilder.messages(
                        config: .defaultConfig,
                        text: input,
                        language: .polish
                    )[1].content
            )
        }
        #expect(Set(requestedInputs) == nonExcludedInputs)
        #expect(requestedInputs.count == nonExcludedInputs.count)
        for fixture in cases where fixture.excluded {
            #expect(!requestedInputs.contains(fixture.input))
        }

        let outputData = try Data(contentsOf: outputsURL)
        let outputObject = try #require(JSONSerialization.jsonObject(with: outputData) as? [String: Any])
        #expect(outputObject["model"] as? String == PromptBuilder.defaultModelID)
        let recorded = try #require(outputObject["outputs"] as? [String: Any])
        #expect(recorded.count == 25)
        #expect(Set(recorded.keys) == Set(cases.map(\.id)))
        #expect(outputText.contains("wrongly rejected: 0"))
        #expect(outputText.contains("Polish correction score: 25/25 ok (100.0%)"))
        #expect(!outputText.contains(apiKey))
        #expect(!errorText.contains(apiKey))
        #expect(!String(decoding: outputData, as: UTF8.self).contains(apiKey))
    }
}
