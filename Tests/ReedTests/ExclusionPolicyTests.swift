import Testing

@testable import ReedCore

@Suite("Exclusion policy")
struct ExclusionPolicyTests {
    private let policy = ExclusionPolicy()

    @Test("Terminals, code editors and password managers are excluded")
    func excludedApps() {
        #expect(policy.isAppExcluded("com.apple.Terminal"))
        #expect(policy.isAppExcluded("com.googlecode.iterm2"))
        #expect(policy.isAppExcluded("com.apple.dt.Xcode"))
        #expect(policy.isAppExcluded("com.microsoft.VSCode"))
        #expect(policy.isAppExcluded("com.jetbrains.intellij"))
        #expect(policy.isAppExcluded("com.jetbrains.pycharm"))
        #expect(policy.isAppExcluded("com.1password.1password"))
        #expect(policy.isAppExcluded("com.bitwarden.desktop"))
    }

    @Test("Everyday writing apps are allowed")
    func allowedApps() {
        #expect(!policy.isAppExcluded("com.apple.TextEdit"))
        #expect(!policy.isAppExcluded("com.apple.Notes"))
        #expect(!policy.isAppExcluded("com.apple.mail"))
        #expect(!policy.isAppExcluded("com.apple.Safari"))
        #expect(!policy.isAppExcluded("com.google.Chrome"))
        #expect(!policy.isAppExcluded(nil))
        #expect(!policy.isAppExcluded(""))
    }

    @Test("Editable roles and search fields are classified")
    func fieldRoles() {
        #expect(policy.allowsField(bundleID: "com.apple.TextEdit", role: "AXTextArea", subrole: nil))
        #expect(policy.allowsField(bundleID: "com.apple.mail", role: "AXTextField", subrole: nil))
        #expect(!policy.allowsField(bundleID: "com.apple.TextEdit", role: "AXButton", subrole: nil))
        #expect(!policy.allowsField(bundleID: "com.apple.TextEdit", role: "AXTextArea", subrole: "AXSearchField"))
        #expect(!policy.allowsField(bundleID: "com.apple.Terminal", role: "AXTextArea", subrole: nil))
    }

    @Test("Secure fields and sensitive metadata are excluded")
    func sensitiveFields() {
        #expect(!policy.allowsField(bundleID: "com.apple.Safari", role: "AXTextField", subrole: "AXSecureTextField"))
        #expect(!policy.allowsField(bundleID: "com.apple.Safari", role: "AXSecureTextField", subrole: nil))
        #expect(ExclusionPolicy.isSensitive(role: "AXTextField", subrole: nil, placeholder: "Hasło"))
        #expect(ExclusionPolicy.isSensitive(role: "AXTextField", subrole: nil, placeholder: "Password"))
        #expect(ExclusionPolicy.isSensitive(role: "AXTextField", subrole: nil, title: "PIN"))
        #expect(ExclusionPolicy.isSensitive(role: "AXTextField", subrole: nil, help: "Card number"))
        #expect(ExclusionPolicy.isSensitive(role: "AXTextField", subrole: nil, placeholder: "Klucz API"))
        #expect(ExclusionPolicy.isSensitive(role: "AXTextField", subrole: nil, placeholder: "CVV"))
        #expect(!ExclusionPolicy.isSensitive(role: "AXTextArea", subrole: nil, placeholder: "Napisz wiadomość"))
        #expect(!ExclusionPolicy.isSensitive(role: "AXTextField", subrole: nil, placeholder: "Wyszukaj"))
    }

    @Test("Custom exclusion list supports wildcards")
    func customWildcards() {
        let custom = ExclusionPolicy(excludedBundleIDs: ["com.example.*", "com.test.App"])
        #expect(custom.isAppExcluded("com.example.Editor"))
        #expect(custom.isAppExcluded("com.test.app"))
        #expect(!custom.isAppExcluded("com.apple.Terminal"))
        #expect(!custom.isAppExcluded("com.example"))
    }
}
