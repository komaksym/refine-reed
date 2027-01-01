import Foundation
import Testing

@testable import ReedCore

private enum SecretStoreTestError: Error {
    case missingPosixPermissions
}

@Suite("Local-file API key store")
struct FileSecretStoreTests {
    private func permissions(of url: URL) throws -> Int {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard let value = attributes[.posixPermissions] as? NSNumber else {
            throw SecretStoreTestError.missingPosixPermissions
        }
        return value.intValue & 0o777
    }

    @Test("Key lifecycle trims input, enforces private permissions and rejects invalid data")
    func keyLifecycleAndPermissions() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("reed-secret-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("RefineReed", isDirectory: true).appendingPathComponent("api-key")
        let store = FileSecretStore(url: url)

        #expect(try store.readAPIKey() == nil)

        try store.writeAPIKey("  fixture-key-not-real \n")
        #expect(try store.readAPIKey() == "fixture-key-not-real")
        #expect(try permissions(of: url.deletingLastPathComponent()) == 0o700)
        #expect(try permissions(of: url) == 0o600)

        try FileManager.default.setAttributes([.posixPermissions: NSNumber(value: 0o644)], ofItemAtPath: url.path)
        try store.writeAPIKey("  second-key-not-real \n")
        #expect(try store.readAPIKey() == "second-key-not-real")
        #expect(try permissions(of: url) == 0o600)

        for blank in ["", "   ", "\n\t \r\n"] {
            #expect(throws: SecretStoreError.emptyKey) {
                try store.writeAPIKey(blank)
            }
        }
        #expect(try store.readAPIKey() == "second-key-not-real")

        try Data("  \n\t \r\n".utf8).write(to: url)
        #expect(try store.readAPIKey() == nil)

        try Data([0xFF, 0xFE]).write(to: url)
        #expect(throws: SecretStoreError.invalidData) {
            _ = try store.readAPIKey()
        }

        try store.deleteAPIKey()
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(try store.readAPIKey() == nil)
        try store.deleteAPIKey()

        let applicationSupport = try #require(
            FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        )
        let expected =
            applicationSupport
            .appendingPathComponent("RefineReed", isDirectory: true)
            .appendingPathComponent("api-key")
        #expect(FileSecretStore.defaultURL().standardizedFileURL == expected.standardizedFileURL)
    }
}
