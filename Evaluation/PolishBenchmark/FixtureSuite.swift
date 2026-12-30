import Foundation

struct FixtureCase: Decodable, Equatable, Sendable {
    let id: String
    let input: String
    let excluded: Bool
}

enum BenchmarkError: Error, LocalizedError {
    case message(String)

    var errorDescription: String? {
        switch self {
        case .message(let message):
            return message
        }
    }
}

enum FixtureSuite {
    private struct Document: Decodable {
        let schemaVersion: Int
        let cases: [FixtureCase]

        enum CodingKeys: String, CodingKey {
            case schemaVersion = "schema_version"
            case cases
        }
    }

    static func load(from url: URL) throws -> [FixtureCase] {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw BenchmarkError.message(
                "could not read fixtures at \(url.path): \(error.localizedDescription)"
            )
        }
        let document: Document
        do {
            document = try JSONDecoder().decode(Document.self, from: data)
        } catch {
            throw BenchmarkError.message(
                "could not decode fixtures at \(url.path): \(error.localizedDescription)"
            )
        }
        guard document.schemaVersion == 1 else {
            throw BenchmarkError.message("fixture schema_version must be 1")
        }
        guard !document.cases.isEmpty else {
            throw BenchmarkError.message("fixture suite must contain at least one case")
        }
        var seen = Set<String>()
        for fixture in document.cases {
            guard !fixture.id.isEmpty else {
                throw BenchmarkError.message("fixture case id must not be empty")
            }
            guard seen.insert(fixture.id).inserted else {
                throw BenchmarkError.message("duplicate fixture case id: \(fixture.id)")
            }
            guard !fixture.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw BenchmarkError.message("fixture \(fixture.id) input must not be empty")
            }
        }
        return document.cases
    }
}

struct BenchmarkPaths {
    let root: URL

    var fixtures: URL {
        root.appendingPathComponent("Evaluation/fixtures/polish_correction_cases.json")
    }

    var englishFixtures: URL {
        root.appendingPathComponent("Evaluation/fixtures/english_correction_cases.json")
    }

    var scorer: URL {
        root.appendingPathComponent("Evaluation/score.py")
    }

    static func discover(root: URL? = nil) throws -> BenchmarkPaths {
        let fileManager = FileManager.default
        let base =
            root
            ?? URL(fileURLWithPath: fileManager.currentDirectoryPath, isDirectory: true)
        let paths = BenchmarkPaths(root: base.standardizedFileURL)
        if fileManager.fileExists(atPath: paths.scorer.path),
            fileManager.fileExists(atPath: paths.fixtures.path),
            fileManager.fileExists(atPath: paths.englishFixtures.path)
        {
            return paths
        }
        throw BenchmarkError.message(
            "could not locate Evaluation/score.py and fixtures under \(paths.root.path); run from the repository root or pass --root"
        )
    }
}
