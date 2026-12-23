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

    private static let sensitivePhrases: [[String]] = [
        "card number", "numer karty", "credit card", "karta kredytowa",
        "seed phrase", "recovery phrase", "private key", "api key", "klucz api",
        "one-time code", "one time code", "kod sms", "verification code",
        "confirm password", "repeat password", "current password", "new password",
        "potwierdzenie hasla", "potwierdzenie haslo", "potwierdz haslo", "powtorz haslo",
        "powtorz hasla",
    ].map(tokens(for:))

    private static let sensitiveTokens: Set<String> = Set(
        [
            "password", "passwords", "passwd", "passcode", "passphrase",
            "haslo", "hasla", "haslu", "haslem", "hasle", "hasel", "haslach", "haslami",
            "pin", "pins", "cvv", "cvc", "secret", "secrets", "token", "tokens",
            "seed", "mfa", "2fa", "otp",
        ].map(PolishTextNormalizer.fold)
    )

    private static func tokens(for text: String) -> [String] {
        PolishTextNormalizer.fold(text).split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    public static func isSensitive(
        role: String?,
        subrole: String?,
        placeholder: String? = nil,
        title: String? = nil,
        help: String? = nil,
        description: String? = nil
    ) -> Bool {
        if role == "AXSecureTextField" || subrole == "AXSecureTextField" { return true }
        let metadata = [placeholder, title, help, description].compactMap { $0 }.joined(separator: " ")
        guard !metadata.isEmpty else { return false }
        let normalizedTokens = tokens(for: metadata)
        guard !normalizedTokens.isEmpty else { return false }
        for phrase in sensitivePhrases where contains(phrase, in: normalizedTokens) {
            return true
        }
        return normalizedTokens.contains { sensitiveTokens.contains($0) }
    }

    private static func contains(_ phrase: [String], in tokens: [String]) -> Bool {
        guard !phrase.isEmpty, tokens.count >= phrase.count else { return false }
        for start in 0...(tokens.count - phrase.count) {
            var matched = true
            for offset in 0..<phrase.count where tokens[start + offset] != phrase[offset] {
                matched = false
                break
            }
            if matched { return true }
        }
        return false
    }

    public func allowsField(
        bundleID: String?,
        role: String?,
        subrole: String?,
        placeholder: String? = nil,
        title: String? = nil,
        help: String? = nil,
        description: String? = nil
    ) -> Bool {
        guard !isAppExcluded(bundleID) else { return false }
        guard let role, Self.editableRoles.contains(role) else { return false }
        if subrole == "AXSearchField" { return false }
        if Self.isSensitive(
            role: role,
            subrole: subrole,
            placeholder: placeholder,
            title: title,
            help: help,
            description: description
        ) {
            return false
        }
        return true
    }
}
