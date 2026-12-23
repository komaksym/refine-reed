import Foundation
import Security
import Testing

@testable import ReedCore

private final class RecordingKeychainBackend: KeychainBackend {
    var copyStatus: OSStatus = errSecItemNotFound
    var copyItem: Any?
    var updateStatus: OSStatus = errSecSuccess
    var queuedUpdateStatuses: [OSStatus] = []
    var addStatus: OSStatus = errSecSuccess
    var deleteStatus: OSStatus = errSecSuccess

    private(set) var copyQueries: [[String: Any]] = []
    private(set) var updateCalls: [(query: [String: Any], attributes: [String: Any])] = []
    private(set) var addCalls: [[String: Any]] = []
    private(set) var deleteCalls: [[String: Any]] = []

    func copyMatching(_ query: [String: Any]) -> (OSStatus, Any?) {
        copyQueries.append(query)
        return (copyStatus, copyItem)
    }

    func update(_ query: [String: Any], attributes: [String: Any]) -> OSStatus {
        updateCalls.append((query, attributes))
        if !queuedUpdateStatuses.isEmpty {
            return queuedUpdateStatuses.removeFirst()
        }
        return updateStatus
    }

    func add(_ attributes: [String: Any]) -> OSStatus {
        addCalls.append(attributes)
        return addStatus
    }

    func delete(_ query: [String: Any]) -> OSStatus {
        deleteCalls.append(query)
        return deleteStatus
    }
}

@Suite("Keychain item store atomicity and error mapping")
struct KeychainStoreTests {
    private let service = "com.example.reed.tests"
    private let account = "api-key"

    private func makeStore(
        backend: RecordingKeychainBackend
    ) -> KeychainItemStore {
        KeychainItemStore(service: service, account: account, backend: backend)
    }

    private func isPinnedNonSynchronizable(_ value: Any?) -> Bool {
        (value as? NSNumber)?.boolValue == false
    }

    @Test("Existing Keychain items update in place without delete or add")
    func atomicUpdateInPlace() throws {
        let backend = RecordingKeychainBackend()
        let store = makeStore(backend: backend)

        try store.writeAPIKey("  fixture-key-not-real \n")

        #expect(backend.deleteCalls.isEmpty)
        #expect(backend.addCalls.isEmpty)
        #expect(backend.updateCalls.count == 1)
        let call = try #require(backend.updateCalls.first)
        #expect(call.query[kSecClass as String] as? String == kSecClassGenericPassword as String)
        #expect(call.query[kSecAttrService as String] as? String == service)
        #expect(call.query[kSecAttrAccount as String] as? String == account)
        #expect(isPinnedNonSynchronizable(call.query[kSecAttrSynchronizable as String]))
        #expect(
            call.attributes[kSecAttrAccessible as String] as? String
                == kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String
        )
        #expect(call.attributes[kSecAttrSynchronizable as String] as? Bool == false)
        #expect(call.attributes[kSecValueData as String] as? Data == Data("fixture-key-not-real".utf8))
    }

    @Test("Missing Keychain items are added with pinned security attributes")
    func addFallbackUsesPinnedAttributes() throws {
        let backend = RecordingKeychainBackend()
        backend.updateStatus = errSecItemNotFound
        let store = makeStore(backend: backend)

        try store.writeAPIKey("fixture-key-not-real")

        #expect(backend.deleteCalls.isEmpty)
        #expect(backend.updateCalls.count == 1)
        #expect(backend.addCalls.count == 1)
        let added = try #require(backend.addCalls.first)
        #expect(added[kSecClass as String] as? String == kSecClassGenericPassword as String)
        #expect(added[kSecAttrService as String] as? String == service)
        #expect(added[kSecAttrAccount as String] as? String == account)
        #expect(added[kSecAttrSynchronizable as String] as? Bool == false)
        #expect(isPinnedNonSynchronizable(added[kSecAttrSynchronizable as String]))
        #expect(
            added[kSecAttrAccessible as String] as? String
                == kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String
        )
        #expect(added[kSecValueData as String] as? Data == Data("fixture-key-not-real".utf8))
    }

    @Test("A concurrent add falls back to updating the existing item")
    func concurrentAddRetriesUpdate() throws {
        let backend = RecordingKeychainBackend()
        backend.queuedUpdateStatuses = [errSecItemNotFound, errSecSuccess]
        backend.addStatus = errSecDuplicateItem
        let store = makeStore(backend: backend)

        try store.writeAPIKey("fixture-key-not-real")

        #expect(backend.deleteCalls.isEmpty)
        #expect(backend.updateCalls.count == 2)
        #expect(backend.addCalls.count == 1)
    }

    @Test("Read errors are distinct from a missing key and invalid data")
    func readErrors() throws {
        let backend = RecordingKeychainBackend()
        let store = makeStore(backend: backend)

        #expect(try store.readAPIKey() == nil)

        backend.copyStatus = errSecInteractionNotAllowed
        #expect(throws: SecretStoreError.read(errSecInteractionNotAllowed)) {
            _ = try store.readAPIKey()
        }
        #expect(SecretStoreError.read(errSecInteractionNotAllowed).message != SecretStoreError.invalidData.message)

        backend.copyStatus = errSecSuccess
        backend.copyItem = Data("  fixture-key-not-real\n".utf8)
        #expect(try store.readAPIKey() == "fixture-key-not-real")

        backend.copyItem = Data([0xFF, 0xFE])
        #expect(throws: SecretStoreError.invalidData) {
            _ = try store.readAPIKey()
        }
    }

    @Test("Write and delete errors map to distinct Keychain failures")
    func writeAndDeleteErrors() throws {
        let backend = RecordingKeychainBackend()
        let store = makeStore(backend: backend)

        backend.updateStatus = errSecInteractionNotAllowed
        #expect(throws: SecretStoreError.write(errSecInteractionNotAllowed)) {
            try store.writeAPIKey("fixture-key-not-real")
        }
        #expect(backend.deleteCalls.isEmpty)
        #expect(backend.addCalls.isEmpty)

        backend.updateStatus = errSecItemNotFound
        backend.addStatus = errSecInteractionNotAllowed
        #expect(throws: SecretStoreError.write(errSecInteractionNotAllowed)) {
            try store.writeAPIKey("fixture-key-not-real")
        }
        #expect(backend.addCalls.count == 1)
        #expect(backend.deleteCalls.isEmpty)

        backend.deleteStatus = errSecInteractionNotAllowed
        #expect(throws: SecretStoreError.delete(errSecInteractionNotAllowed)) {
            try store.deleteAPIKey()
        }
        #expect(
            SecretStoreError.read(errSecInteractionNotAllowed).message
                != SecretStoreError.write(errSecInteractionNotAllowed).message
        )
        #expect(
            SecretStoreError.write(errSecInteractionNotAllowed).message
                != SecretStoreError.delete(errSecInteractionNotAllowed).message
        )
    }
}
