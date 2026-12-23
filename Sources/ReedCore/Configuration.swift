import Foundation
import Security

public struct AppConfig: Codable, Equatable, Sendable {
    public var modelID: String
    public var promptOverride: String
    public var excludedBundleIDs: [String]
    public var launchAtLogin: Bool

    public init(
        modelID: String = PromptBuilder.defaultModelID,
        promptOverride: String = "",
        excludedBundleIDs: [String] = ExclusionPolicy.defaultExcludedBundleIDs,
        launchAtLogin: Bool = false
    ) {
        self.modelID = modelID
        self.promptOverride = promptOverride
        self.excludedBundleIDs = excludedBundleIDs
        self.launchAtLogin = launchAtLogin
    }

    public static let defaultConfig = AppConfig()

    public var normalizedModelID: String {
        modelID.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

public protocol ConfigStore: AnyObject {
    func load() -> AppConfig
    func save(_ config: AppConfig)
}

public final class UserDefaultsConfigStore: ConfigStore {
    private let defaults: UserDefaults
    private let key: String

    public init(defaults: UserDefaults = .standard, key: String = "refineReed.config.v1") {
        self.defaults = defaults
        self.key = key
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
    case invalidData

    public var message: String {
        switch self {
        case .keychain(let status):
            return "Keychain error \(status)."
        case .invalidData:
            return "The saved API key could not be read."
        }
    }
}

/// Stores the single OpenRouter API key in the login Keychain, never in files or logs.
public final class KeychainSecretStore: SecretStore {
    public let service: String
    public let account: String

    public init(
        service: String = "com.refinereed.app.openrouter",
        account: String = "openrouter-api-key"
    ) {
        self.service = service
        self.account = account
    }

    private var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    public func readAPIKey() throws -> String? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw SecretStoreError.keychain(status) }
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
        try deleteAPIKey()
        var query = baseQuery
        query[kSecValueData as String] = Data(trimmed.utf8)
        query[kSecAttrLabel as String] = "Refine Reed OpenRouter API Key"
        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else { throw SecretStoreError.keychain(status) }
    }

    public func deleteAPIKey() throws {
        let status = SecItemDelete(baseQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw SecretStoreError.keychain(status)
        }
    }
}
