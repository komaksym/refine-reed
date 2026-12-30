import Foundation
import Security

public struct AppConfig: Codable, Equatable, Sendable {
    public var modelID: String
    public var promptOverride: String
    public var englishPromptOverride: String
    public var languageMode: ProofreadingLanguageMode
    public var excludedBundleIDs: [String]
    public var launchAtLogin: Bool

    private enum CodingKeys: String, CodingKey {
        case modelID
        case promptOverride
        case englishPromptOverride
        case languageMode
        case excludedBundleIDs
        case launchAtLogin
    }

    public init(
        modelID: String = PromptBuilder.defaultModelID,
        promptOverride: String = "",
        englishPromptOverride: String = "",
        languageMode: ProofreadingLanguageMode = .auto,
        excludedBundleIDs: [String] = ExclusionPolicy.defaultExcludedBundleIDs,
        launchAtLogin: Bool = false
    ) {
        self.modelID = modelID
        self.promptOverride = promptOverride
        self.englishPromptOverride = englishPromptOverride
        self.languageMode = languageMode
        self.excludedBundleIDs = excludedBundleIDs
        self.launchAtLogin = launchAtLogin
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        modelID = try container.decodeIfPresent(String.self, forKey: .modelID) ?? PromptBuilder.defaultModelID
        promptOverride = try container.decodeIfPresent(String.self, forKey: .promptOverride) ?? ""
        englishPromptOverride = try container.decodeIfPresent(String.self, forKey: .englishPromptOverride) ?? ""
        if let rawMode = try container.decodeIfPresent(String.self, forKey: .languageMode),
            let decodedMode = ProofreadingLanguageMode(rawValue: rawMode)
        {
            languageMode = decodedMode
        } else {
            languageMode = .auto
        }
        excludedBundleIDs =
            try container.decodeIfPresent([String].self, forKey: .excludedBundleIDs)
            ?? ExclusionPolicy.defaultExcludedBundleIDs
        launchAtLogin = try container.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? false
    }

    public static let defaultConfig = AppConfig()

    public var normalizedModelID: String {
        modelID.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func promptOverride(for language: ProofreadingLanguage) -> String {
        switch language {
        case .polish: return promptOverride
        case .english: return englishPromptOverride
        }
    }
}

public protocol ConfigStore: AnyObject {
    func load() -> AppConfig
    func save(_ config: AppConfig)
    var hasSavedConfig: Bool { get }
}

public extension ConfigStore {
    var hasSavedConfig: Bool { true }
}

public final class UserDefaultsConfigStore: ConfigStore {
    private let defaults: UserDefaults
    private let key: String

    public init(defaults: UserDefaults = .standard, key: String = "refineReed.config.v1") {
        self.defaults = defaults
        self.key = key
    }

    public var hasSavedConfig: Bool {
        defaults.data(forKey: key) != nil
    }

    public func load() -> AppConfig {
        guard let data = defaults.data(forKey: key),
            let decoded = try? JSONDecoder().decode(AppConfig.self, from: data)
        else {
            return .defaultConfig
        }
        return decoded
    }

    public func save(_ config: AppConfig) {
        guard let data = try? JSONEncoder().encode(config) else { return }
        defaults.set(data, forKey: key)
    }
}

public protocol SecretStore: AnyObject {
    func readAPIKey() throws -> String?
    func writeAPIKey(_ key: String) throws
    func deleteAPIKey() throws
}

public enum SecretStoreError: Error, Equatable {
    case keychain(OSStatus)
    case read(OSStatus)
    case write(OSStatus)
    case delete(OSStatus)
    case invalidData

    public var message: String {
        switch self {
        case .keychain(let status):
            return "Keychain error \(status)."
        case .read(let status):
            return "Could not read the API key from Keychain (error \(status))."
        case .write(let status):
            return "Could not save the API key to Keychain (error \(status))."
        case .delete(let status):
            return "Could not remove the API key from Keychain (error \(status))."
        case .invalidData:
            return "The saved API key could not be read."
        }
    }
}

public protocol KeychainBackend: AnyObject {
    func copyMatching(_ query: [String: Any]) -> (OSStatus, Any?)
    func update(_ query: [String: Any], attributes: [String: Any]) -> OSStatus
    func add(_ attributes: [String: Any]) -> OSStatus
    func delete(_ query: [String: Any]) -> OSStatus
}

public final class SystemKeychainBackend: KeychainBackend {
    public init() {}

    public func copyMatching(_ query: [String: Any]) -> (OSStatus, Any?) {
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        return (status, item)
    }

    public func update(_ query: [String: Any], attributes: [String: Any]) -> OSStatus {
        SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
    }

    public func add(_ attributes: [String: Any]) -> OSStatus {
        SecItemAdd(attributes as CFDictionary, nil)
    }

    public func delete(_ query: [String: Any]) -> OSStatus {
        SecItemDelete(query as CFDictionary)
    }
}

/// Keychain item storage with in-place updates and pinned device-only attributes.
public final class KeychainItemStore {
    public let service: String
    public let account: String
    public let label: String
    private let backend: KeychainBackend

    public init(
        service: String,
        account: String,
        label: String = "Refine Reed OpenRouter API Key",
        backend: KeychainBackend = SystemKeychainBackend()
    ) {
        self.service = service
        self.account = account
        self.label = label
        self.backend = backend
    }

    private var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: kCFBooleanFalse as Any,
        ]
    }

    public func readAPIKey() throws -> String? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        let (status, item) = backend.copyMatching(query)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw SecretStoreError.read(status) }
        guard let data = item as? Data, let key = String(data: data, encoding: .utf8) else {
            throw SecretStoreError.invalidData
        }
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    public func writeAPIKey(_ key: String) throws {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            try deleteAPIKey()
            return
        }
        let data = Data(trimmed.utf8)
        let updateAttributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrLabel as String: label,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String,
            kSecAttrSynchronizable as String: kCFBooleanFalse as Any,
        ]
        let updateStatus = backend.update(baseQuery, attributes: updateAttributes)
        if updateStatus == errSecSuccess { return }
        guard updateStatus == errSecItemNotFound else {
            throw SecretStoreError.write(updateStatus)
        }

        var addQuery = baseQuery
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrLabel as String] = label
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String
        addQuery[kSecAttrSynchronizable as String] = kCFBooleanFalse
        let addStatus = backend.add(addQuery)
        if addStatus == errSecSuccess { return }
        if addStatus == errSecDuplicateItem {
            let retryStatus = backend.update(baseQuery, attributes: updateAttributes)
            guard retryStatus == errSecSuccess else { throw SecretStoreError.write(retryStatus) }
            return
        }
        throw SecretStoreError.write(addStatus)
    }

    public func deleteAPIKey() throws {
        let status = backend.delete(baseQuery)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw SecretStoreError.delete(status)
        }
    }
}

/// Stores the single OpenRouter API key in the login Keychain, never in files or logs.
public final class KeychainSecretStore: SecretStore {
    public let service: String
    public let account: String
    private let store: KeychainItemStore

    public init(
        service: String = "com.refinereed.app.openrouter",
        account: String = "openrouter-api-key"
    ) {
        self.service = service
        self.account = account
        self.store = KeychainItemStore(service: service, account: account)
    }

    public func readAPIKey() throws -> String? {
        try store.readAPIKey()
    }

    public func writeAPIKey(_ key: String) throws {
        try store.writeAPIKey(key)
    }

    public func deleteAPIKey() throws {
        try store.deleteAPIKey()
    }
}
