import Foundation

/// Local App Exclusion List and sensitive field checks.
public struct ExclusionPolicy: Equatable, Sendable {
    public let excludedBundleIDs: [String]

    public init(excludedBundleIDs: [String] = ExclusionPolicy.defaultExcludedBundleIDs) {
        self.excludedBundleIDs = excludedBundleIDs
    }

    public static let editableRoles: Set<String> = [
        "AXTextArea",
        "AXTextField",
        "AXComboBox",
    ]

    public static let defaultExcludedBundleIDs: [String] = [
        "com.apple.Terminal",
        "com.googlecode.iterm2",
        "com.mitchellh.ghostty",
        "dev.warp.Warp-Stable",
        "co.zeit.hyper",
        "com.apple.dt.Xcode",
        "com.microsoft.VSCode",
        "com.microsoft.VSCodeInsiders",
        "com.todesktop.230313mzl4w4u92",
        "com.exafunction.windsurf",
        "com.jetbrains.*",
        "com.sublimetext.4",
        "com.sublime-text",
        "org.vim.MacVim",
        "com.qvacua.VimR",
        "com.github.GitHubClient",
        "com.apple.ScriptEditor2",
        "com.apple.Automator",
        "com.1password.1password",
        "com.agilebits.onepassword7",
        "com.bitwarden.desktop",
        "com.apple.Passwords",
        "com.dashlane.dashlane",
        "com.keepersecurity.passwordmanager",
        "com.lastpass.LastPass",
        "com.apple.keychainaccess",
    ]

    public func isAppExcluded(_ bundleID: String?) -> Bool {
        guard let bundleID, !bundleID.isEmpty else { return false }
        let lowered = bundleID.lowercased()
        for entry in excludedBundleIDs {
            let normalized = entry.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !normalized.isEmpty else { continue }
            if normalized.hasSuffix("*") {
                if lowered.hasPrefix(String(normalized.dropLast())) { return true }
            } else if lowered == normalized {
                return true
            }
        }
        return false
    }

    public static func isSensitive(
        role: String?,
        subrole: String?,
        placeholder: String? = nil,
        title: String? = nil,
        help: String? = nil
    ) -> Bool {
        if role == "AXSecureTextField" || subrole == "AXSecureTextField" { return true }
        let metadata = [placeholder, title, help].compactMap { $0 }.joined(separator: " ")
        guard !metadata.isEmpty else { return false }
        let lowered = PolishTextNormalizer.fold(metadata)
        let phrases = [
            "card number", "numer karty", "credit card", "karta kredytowa",
            "seed phrase", "recovery phrase", "private key", "api key", "klucz api",
            "one-time code", "one time code", "kod sms", "verification code",
        ]
        for phrase in phrases where lowered.contains(phrase) { return true }
        let tokens = lowered.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let sensitiveTokens: Set<String> = [
            "password", "passwd", "passcode", "haslo", "hasła", "pin", "pins",
            "cvv", "cvc", "secret", "token", "seed", "mfa", "2fa", "passphrase",
        ]
        return tokens.contains { sensitiveTokens.contains($0) }
    }

    public func allowsField(
        bundleID: String?,
        role: String?,
        subrole: String?,
        placeholder: String? = nil,
        title: String? = nil,
        help: String? = nil
    ) -> Bool {
        guard !isAppExcluded(bundleID) else { return false }
        guard let role, Self.editableRoles.contains(role) else { return false }
        if subrole == "AXSearchField" { return false }
        if Self.isSensitive(role: role, subrole: subrole, placeholder: placeholder, title: title, help: help) {
            return false
        }
        return true
    }
}
