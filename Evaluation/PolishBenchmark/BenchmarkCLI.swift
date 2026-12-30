import Darwin
import Foundation
import ReedCore

struct BenchmarkOptions: Equatable {
    let live: Bool
    let root: URL?
    let endpoint: URL
    let outputsPath: URL?
    let showHelp: Bool
}

private struct BenchmarkRequestFailure: Error {
    let fixtureID: String
    let detail: String
}

enum BenchmarkCLI {
    private static let helpText = """
        Polish correction benchmark with synthetic fixtures and the production pipeline.

        Usage:
          swift run PolishBenchmark --dry-run [--root PATH] [--endpoint URL]
          OPENROUTER_API_KEY=... swift run PolishBenchmark --live [--root PATH] [--endpoint URL] [--outputs PATH]

        Options:
          --dry-run       Evaluate the production language gate without network access (default).
          --live          Explicit opt-in to send allowed non-excluded cases through OpenRouterClient.
                          Requires OPENROUTER_API_KEY in the environment; the key is never printed.
          --root PATH     Explicit repository root containing Evaluation/; defaults to the current directory.
          --endpoint URL  Override the OpenRouter endpoint. HTTPS or loopback HTTP only.
          --outputs PATH  Save recorded live outputs JSON before running Evaluation/score.py.
          -h, --help      Show this help.

        Fixture discovery never searches ancestor directories. Run from the repository root or pass --root.
        Excluded fixtures are always skipped before the client. Live results are scored by Evaluation/score.py.
        """

    static func run(
        arguments: [String],
        environment: [String: String],
        writeOutput: (String) -> Void,
        writeError: (String) -> Void
    ) async -> Int {
        let options: BenchmarkOptions
        do {
            options = try parse(arguments: arguments)
        } catch {
            writeError("PolishBenchmark: error: \(error.localizedDescription)")
            return 2
        }
        if options.showHelp {
            writeOutput(helpText)
            return 0
        }

        var apiKey: String?
        if options.live {
            let trimmed = (environment["OPENROUTER_API_KEY"] ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                writeError(
                    "PolishBenchmark: error: --live requires OPENROUTER_API_KEY in the environment."
                )
                return 2
            }
            apiKey = trimmed
        }

        let paths: BenchmarkPaths
        let cases: [FixtureCase]
        let englishCases: [FixtureCase]
        do {
            paths = try BenchmarkPaths.discover(root: options.root)
            cases = try FixtureSuite.load(from: paths.fixtures)
            englishCases = try FixtureSuite.load(from: paths.englishFixtures)
        } catch {
            writeError("PolishBenchmark: error: \(error.localizedDescription)")
            return 2
        }

        let plan = BenchmarkPlanner.plan(cases: cases, mode: .polishOnly)
        for line in BenchmarkSummary.lines(plan: plan, live: options.live, label: "Polish") {
            writeOutput(line)
        }
        let englishPlan = BenchmarkPlanner.plan(cases: englishCases, mode: .englishOnly)
        for line in BenchmarkSummary.lines(plan: englishPlan, live: options.live, label: "English") {
            writeOutput(line)
        }
        guard options.live, let apiKey else { return 0 }

        let outputs: [String: String]
        do {
            outputs = try await requestOutputs(
                plan: plan,
                apiKey: apiKey,
                endpoint: options.endpoint,
                language: .polish
            )
        } catch {
            writeError("PolishBenchmark: error: \(errorMessage(for: error, apiKey: apiKey))")
            return 2
        }

        let temporaryOutputs = options.outputsPath == nil
        let outputsURL =
            options.outputsPath
            ?? FileManager.default.temporaryDirectory
                .appendingPathComponent("polish-benchmark-\(UUID().uuidString).json")
        let code: Int
        do {
            try writeOutputs(outputs, to: outputsURL)
            code = runScorer(
                paths: paths,
                outputsURL: outputsURL,
                writeOutput: writeOutput,
                writeError: writeError
            )
        } catch {
            writeError(
                "PolishBenchmark: error: \(redact(error.localizedDescription, apiKey: apiKey))"
            )
            code = 2
        }
        if temporaryOutputs {
            try? FileManager.default.removeItem(at: outputsURL)
        }
        return code
    }

    private static func parse(arguments: [String]) throws -> BenchmarkOptions {
        var live = false
        var dryRun = false
        var showHelp = false
        var endpoint = OpenRouterClient.defaultEndpoint
        var root: URL?
        var outputsPath: URL?
        var index = 0

        while index < arguments.count {
            let argument = arguments[index]
            switch argument {
            case "-h", "--help":
                showHelp = true
            case "--live":
                live = true
            case "--dry-run":
                dryRun = true
            case "--root":
                index += 1
                guard index < arguments.count, !arguments[index].isEmpty else {
                    throw BenchmarkError.message("--root requires a path")
                }
                root = absoluteURL(path: arguments[index])
            case "--endpoint":
                index += 1
                guard index < arguments.count,
                    let url = URL(string: arguments[index]),
                    !arguments[index].isEmpty
                else {
                    throw BenchmarkError.message("--endpoint requires a URL")
                }
                guard OpenRouterClient.isAllowedEndpoint(url) else {
                    throw BenchmarkError.message("--endpoint must use HTTPS or loopback HTTP")
                }
                endpoint = url
            case "--outputs":
                index += 1
                guard index < arguments.count, !arguments[index].isEmpty else {
                    throw BenchmarkError.message("--outputs requires a path")
                }
                outputsPath = absoluteURL(path: arguments[index])
            default:
                throw BenchmarkError.message("unknown argument: \(argument)")
            }
            index += 1
        }

        if live && dryRun {
            throw BenchmarkError.message("--live and --dry-run cannot be combined")
        }
        if outputsPath != nil && !live {
            throw BenchmarkError.message("--outputs requires --live")
        }
        if showHelp {
            return BenchmarkOptions(
                live: false,
                root: root,
                endpoint: endpoint,
                outputsPath: nil,
                showHelp: true
            )
        }
        return BenchmarkOptions(
            live: live,
            root: root,
            endpoint: endpoint,
            outputsPath: outputsPath,
            showHelp: false
        )
    }

    private static func absoluteURL(path: String) -> URL {
        if path.hasPrefix("/") {
            return URL(fileURLWithPath: path).standardizedFileURL
        }
        let current = URL(
            fileURLWithPath: FileManager.default.currentDirectoryPath,
            isDirectory: true
        )
        return current.appendingPathComponent(path).standardizedFileURL
    }

    private static func requestOutputs(
        plan: BenchmarkPlan,
        apiKey: String,
        endpoint: URL,
        language: ProofreadingLanguage
    ) async throws -> [String: String] {
        let client = OpenRouterClient(endpoint: endpoint)
        let config = AppConfig.defaultConfig
        var outputs: [String: String] = [:]

        for entry in plan.entries {
            let fixture = entry.fixture
            guard entry.requestsModel else {
                outputs[fixture.id] = fixture.input
                continue
            }
            do {
                let payload = try await client.suggest(
                    config: config,
                    apiKey: apiKey,
                    text: fixture.input,
                    language: language
                )
                outputs[fixture.id] = payload?.suggestion ?? fixture.input
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                let detail = (error as? WatcherError)?.message ?? "request failed"
                throw BenchmarkRequestFailure(fixtureID: fixture.id, detail: detail)
            }
        }
        return outputs
    }

    private static func writeOutputs(_ outputs: [String: String], to url: URL) throws {
        let object: [String: Any] = [
            "model": AppConfig.defaultConfig.normalizedModelID,
            "outputs": outputs,
        ]
        let data = try JSONSerialization.data(
            withJSONObject: object,
            options: [.prettyPrinted, .sortedKeys]
        )
        try data.write(to: url, options: .atomic)
    }

    private static func runScorer(
        paths: BenchmarkPaths,
        outputsURL: URL,
        writeOutput: (String) -> Void,
        writeError: (String) -> Void
    ) -> Int {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = [
            "python3",
            paths.scorer.path,
            "--fixtures",
            paths.fixtures.path,
            "--outputs",
            outputsURL.path,
        ]
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        var scorerEnvironment = ProcessInfo.processInfo.environment
        scorerEnvironment.removeValue(forKey: "OPENROUTER_API_KEY")
        process.environment = scorerEnvironment

        do {
            try process.run()
        } catch {
            writeError(
                "PolishBenchmark: error: could not run offline scorer: \(error.localizedDescription)"
            )
            return 2
        }

        let outputData = stdout.fileHandleForReading.readDataToEndOfFile()
        let errorData = stderr.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        forward(outputData, to: writeOutput)
        forward(errorData, to: writeError)
        return Int(process.terminationStatus)
    }

    private static func forward(_ data: Data, to write: (String) -> Void) {
        guard !data.isEmpty, var text = String(data: data, encoding: .utf8) else { return }
        if text.hasSuffix("\n") {
            text.removeLast()
        }
        if !text.isEmpty {
            write(text)
        }
    }

    private static func errorMessage(for error: Error, apiKey: String) -> String {
        let raw: String
        if let failure = error as? BenchmarkRequestFailure {
            raw = "request failed for \(failure.fixtureID): \(failure.detail)"
        } else if error is CancellationError {
            raw = "request cancelled"
        } else {
            raw = (error as? LocalizedError)?.errorDescription ?? "operation failed"
        }
        return redact(raw, apiKey: apiKey)
    }

    private static func redact(_ text: String, apiKey: String) -> String {
        guard !apiKey.isEmpty else { return text }
        return text.replacingOccurrences(of: apiKey, with: "[redacted]")
    }
}

@main
struct PolishBenchmarkMain {
    static func main() async {
        let code = await BenchmarkCLI.run(
            arguments: Array(CommandLine.arguments.dropFirst()),
            environment: ProcessInfo.processInfo.environment,
            writeOutput: { print($0) },
            writeError: { message in
                FileHandle.standardError.write(Data((message + "\n").utf8))
            }
        )
        exit(Int32(code))
    }
}
