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
    private static let fixturesURL = repoRoot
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

    private func runCLI(
        _ arguments: [String],
        environment: [String: String] = [:]
    ) async -> (code: Int, output: String, error: String) {
        var arguments = arguments
        if !arguments.contains("--root") {
            arguments.append(contentsOf: ["--root", Self.repoRoot.path])
        }
        var output: [String] = []
        var error: [String] = []
        let code = await BenchmarkCLI.run(
            arguments: arguments,
            environment: environment,
            writeOutput: { output.append($0) },
            writeError: { error.append($0) }
        )
        return (code, output.joined(separator: "\n"), error.joined(separator: "\n"))
    }

    private func endpoint(for server: MockOpenRouterServer) -> String {
        server.baseURL.appendingPathComponent("api/v1/chat/completions").absoluteString
    }

    @Test("Path discovery uses only the explicit root and never climbs ancestors")
    func pathDiscoveryNeverClimbsAncestors() throws {
        let fileManager = FileManager.default
        let nestedRoot = Self.repoRoot
            .appendingPathComponent(".build", isDirectory: true)
            .appendingPathComponent("benchmark-root-regression-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: nestedRoot, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: nestedRoot) }

        #expect(throws: (any Error).self) {
            _ = try BenchmarkPaths.discover(root: nestedRoot)
        }

        let discovered = try BenchmarkPaths.discover(root: Self.repoRoot)
        #expect(discovered.root.standardizedFileURL == Self.repoRoot.standardizedFileURL)
        #expect(fileManager.fileExists(atPath: discovered.scorer.path))
        #expect(fileManager.fileExists(atPath: discovered.fixtures.path))
    }

    @Test("Bundled suite routes 19 cases and skips 6 exclusions without wrong rejections")
    func builtInSuitePlanning() throws {
        let cases = try loadCases()
        let plan = BenchmarkPlanner.plan(cases: cases)

        #expect(cases.count == 25)
        #expect(plan.requestEntries.count == 19)
        #expect(plan.skippedExcluded.count == 6)
        #expect(plan.wrongRejections.isEmpty)
        #expect(plan.excludedAllowedByGate.isEmpty)
        #expect(plan.requestEntries.allSatisfy { !$0.fixture.excluded })
        #expect(plan.requestEntries.allSatisfy { $0.gate.isAllowed })

        let englishURL = Self.repoRoot.appendingPathComponent("Evaluation/fixtures/english_correction_cases.json")
        let englishCases = try FixtureSuite.load(from: englishURL)
        let englishPlan = BenchmarkPlanner.plan(cases: englishCases, mode: .englishOnly)
        #expect(englishCases.count == 15)
        #expect(englishPlan.requestEntries.count == 9)
        #expect(englishPlan.skippedExcluded.count == 6)
        #expect(englishPlan.wrongRejections.isEmpty)
        #expect(englishPlan.excludedAllowedByGate.isEmpty)
        #expect(englishPlan.requestEntries.allSatisfy { $0.gate == .allow(.english) })
    }

    @Test("Planner reports wrong rejection and still blocks an excluded case allowed by the gate")
    func planningReportsWrongRejections() {
        let cases = [
            FixtureCase(id: "wrongly-rejected", input: "Dzień dobry.", excluded: false),
            FixtureCase(id: "excluded-leak", input: "Excluded synthetic input.", excluded: true),
        ]
        let plan = BenchmarkPlanner.plan(cases: cases) { fixture in
            fixture.id == "wrongly-rejected" ? .suppress(.noSupportedLanguage) : .allow(.polish)
        }

        #expect(plan.requestEntries.isEmpty)
        #expect(plan.wrongRejections.map(\.fixture.id) == ["wrongly-rejected"])
        #expect(plan.excludedAllowedByGate.map(\.fixture.id) == ["excluded-leak"])

        let report = BenchmarkSummary.lines(plan: plan, live: false).joined(separator: "\n")
        #expect(report.contains("wrongly rejected: 1"))
        #expect(report.contains("WRONGLY REJECTED wrongly-rejected: suppress(noSupportedLanguage)"))
        #expect(report.contains("excluded cases skipped before client: 1"))
        #expect(report.contains("gate allowed excluded cases (still skipped): 1"))
    }

    @Test("Dry run makes zero requests even when OPENROUTER_API_KEY is present")
    func dryRunMakesNoRequests() async throws {
        let server = MockOpenRouterServer { _ in .chatCompletion(content: "{}") }
        try await server.start()
        defer { server.stop() }

        let result = await runCLI(
            ["--dry-run", "--endpoint", endpoint(for: server)],
            environment: ["OPENROUTER_API_KEY": "mock-secret-key-not-real"]
        )

        #expect(result.code == 0)
        #expect(server.requests.isEmpty)
        #expect(result.output.contains("Polish benchmark cases: 25"))
        #expect(result.output.contains("planned model requests: 19"))
        #expect(result.output.contains("excluded cases skipped before client: 6"))
        #expect(result.output.contains("wrongly rejected: 0"))
        #expect(result.output.contains("English benchmark cases: 15"))
        #expect(result.output.contains("English planned model requests: 9"))
        #expect(result.output.contains("English excluded cases skipped before client: 6"))
        #expect(result.output.contains("English wrongly rejected: 0"))
        #expect(result.output.contains("mode: dry-run"))
        #expect(!result.output.contains("mock-secret-key-not-real"))
        #expect(!result.error.contains("mock-secret-key-not-real"))
    }

    @Test("Live mode requires OPENROUTER_API_KEY before any request")
    func liveRequiresEnvironmentKey() async throws {
        let server = MockOpenRouterServer { _ in .chatCompletion(content: "{}") }
        try await server.start()
        defer { server.stop() }

        let result = await runCLI(["--live", "--endpoint", endpoint(for: server)])

        #expect(result.code == 2)
        #expect(server.requests.isEmpty)
        #expect(result.error.contains("OPENROUTER_API_KEY"))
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

        let result = await runCLI(
            ["--live", "--endpoint", endpoint(for: server), "--outputs", outputsURL.path],
            environment: ["OPENROUTER_API_KEY": apiKey]
        )

        #expect(result.code == 0, "\(result.output)\n\(result.error)")
        #expect(result.error.isEmpty)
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
            let system = try #require(messages[0]["content"] as? String)
            let user = try #require(messages[1]["content"] as? String)
            #expect(messages[0]["role"] as? String == "system")
            #expect(system == PromptBuilder.systemPrompt(override: "", language: .polish))
            #expect(system.contains("neutral Polish"))
            #expect(system.contains("\"suggestion\""))
            #expect(user.hasPrefix(marker))
            let input = String(user.dropFirst(marker.count))
            requestedInputs.append(input)
            let expectedMessages = PromptBuilder.messages(
                config: .defaultConfig,
                text: input,
                language: .polish
            )
            #expect(user == expectedMessages[1].content)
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

        #expect(result.output.contains("wrongly rejected: 0"))
        #expect(result.output.contains("Polish correction score: 25/25 ok (100.0%)"))
        #expect(!result.output.contains(apiKey))
        #expect(!result.error.contains(apiKey))
        #expect(!String(decoding: outputData, as: UTF8.self).contains(apiKey))
    }

    @Test("Live HTTP failure reports a sanitized error without leaking the API key")
    func liveErrorDoesNotLeakKey() async throws {
        let apiKey = "mock-secret-key-not-real"
        let server = MockOpenRouterServer { _ in
            .json(["error": ["message": "Invalid credentials \(apiKey) provided"]], status: 401)
        }
        try await server.start()
        defer { server.stop() }

        let result = await runCLI(
            ["--live", "--endpoint", endpoint(for: server)],
            environment: ["OPENROUTER_API_KEY": apiKey]
        )

        #expect(result.code == 2)
        #expect(server.requests.count == 1)
        #expect(!result.output.contains(apiKey))
        #expect(!result.error.contains(apiKey))
        #expect(result.error.contains("request failed for stray-english-001"))
        #expect(result.error.contains("[redacted]"))
    }
}
