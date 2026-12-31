import Foundation
import Testing

@testable import ReedCore

private enum SecretStoreTestError: Error {
    case missingPosixPermissions
}

@Suite("Local-file API key store permissions and lifecycle")
struct FileSecretStoreTests {
    private func makeTempStore() -> (store: FileSecretStore, root: URL) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("reed-secret-tests-\(UUID().uuidString)", isDirectory: true)
        let url = root.appendingPathComponent("RefineReed", isDirectory: true).appendingPathComponent("api-key")
        return (FileSecretStore(url: url), root)
    }

    private func permissions(of url: URL) throws -> Int {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard let value = attributes[.posixPermissions] as? NSNumber else {
            throw SecretStoreTestError.missingPosixPermissions
        }
        return value.intValue
    }

    @Test("A missing key file reads as nil")
    func missingFileReturnsNil() throws {
        let (store, root) = makeTempStore()
        defer { try? FileManager.default.removeItem(at: root) }

        #expect(try store.readAPIKey() == nil)
    }

    @Test("Writing creates a 0700 parent directory and a 0600 file")
    func writeCreatesPrivateDirectoryAndFile() throws {
        let (store, root) = makeTempStore()
        defer { try? FileManager.default.removeItem(at: root) }

        try store.writeAPIKey("  fixture-key-not-real \n")

        let parent = store.url.deletingLastPathComponent()
        var isDirectory: ObjCBool = false
        #expect(FileManager.default.fileExists(atPath: parent.path, isDirectory: &isDirectory))
        #expect(isDirectory.boolValue)
        #expect(try permissions(of: parent) & 0o777 == 0o700)
        #expect(try permissions(of: store.url) & 0o777 == 0o600)
        #expect(String(decoding: try Data(contentsOf: store.url), as: UTF8.self) == "fixture-key-not-real")
    }

    @Test("Reading trims whitespace, treats blank contents as nil and rejects invalid UTF-8")
    func readTrimsAndValidates() throws {
        let (store, root) = makeTempStore()
        defer { try? FileManager.default.removeItem(at: root) }

        try store.writeAPIKey("  fixture-key-not-real \n")
        #expect(try store.readAPIKey() == "fixture-key-not-real")

        try Data("  \n\t \r\n".utf8).write(to: store.url)
        #expect(try store.readAPIKey() == nil)

        try Data([0xFF, 0xFE]).write(to: store.url)
        #expect(throws: SecretStoreError.invalidData) {
            _ = try store.readAPIKey()
        }
    }

    @Test("Overwriting updates cleanly and restores 0600 permissions")
    func overwriteKeepsPrivatePermissions() throws {
        let (store, root) = makeTempStore()
        defer { try? FileManager.default.removeItem(at: root) }

        try store.writeAPIKey("first-key-not-real")
        try FileManager.default.setAttributes(
            [.posixPermissions: NSNumber(value: 0o644)],
            ofItemAtPath: store.url.path
        )
        #expect(try permissions(of: store.url) & 0o777 == 0o644)

        try store.writeAPIKey("  second-key-not-real \n")
        #expect(try store.readAPIKey() == "second-key-not-real")
        #expect(try permissions(of: store.url) & 0o777 == 0o600)
    }

    @Test("Blank or whitespace-only writes throw and leave any saved key intact")
    func blankWriteThrows() throws {
        let (store, root) = makeTempStore()
        defer { try? FileManager.default.removeItem(at: root) }

        for blank in ["", "   ", "\n\t \r\n"] {
            #expect(throws: SecretStoreError.emptyKey) {
                try store.writeAPIKey(blank)
            }
        }
        #expect(try store.readAPIKey() == nil)

        try store.writeAPIKey("fixture-key-not-real")
        #expect(throws: SecretStoreError.emptyKey) {
            try store.writeAPIKey("  \n")
        }
        #expect(try store.readAPIKey() == "fixture-key-not-real")
    }

    @Test("Deleting removes the key file and is idempotent when already absent")
    func deleteRemovesFileIdempotently() throws {
        let (store, root) = makeTempStore()
        defer { try? FileManager.default.removeItem(at: root) }

        try store.writeAPIKey("fixture-key-not-real")
        try store.deleteAPIKey()
        #expect(!FileManager.default.fileExists(atPath: store.url.path))
        #expect(try store.readAPIKey() == nil)

        try store.deleteAPIKey()
        #expect(!FileManager.default.fileExists(atPath: store.url.path))
    }

    @Test("Default URL lives beside the history database in Application Support")
    func defaultURL() throws {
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
