import Testing

@testable import ReedCore

@Suite("Exclusion policy")
struct ExclusionPolicyTests {
    @Test("Excluded apps, sensitive fields and wildcard overrides stay private")
    func privacyPolicy() {
        let policy = ExclusionPolicy()
        for bundleID in [
            "com.apple.Terminal",
            "com.googlecode.iterm2",
            "com.apple.dt.Xcode",
            "com.microsoft.VSCode",
            "com.jetbrains.intellij",
            "com.jetbrains.pycharm",
            "com.1password.1password",
            "com.bitwarden.desktop",
        ] {
            #expect(policy.isAppExcluded(bundleID), "Expected excluded: \(bundleID)")
        }
        for bundleID in ["com.apple.TextEdit", "com.apple.Notes", "com.apple.mail", "com.apple.Safari", nil, ""] {
            #expect(!policy.isAppExcluded(bundleID), "Expected allowed: \(bundleID ?? "nil")")
        }

        #expect(policy.allowsField(bundleID: "com.apple.TextEdit", role: "AXTextArea", subrole: nil))
        #expect(policy.allowsField(bundleID: "com.apple.mail", role: "AXTextField", subrole: nil))
        #expect(!policy.allowsField(bundleID: "com.apple.TextEdit", role: "AXButton", subrole: nil))
        #expect(!policy.allowsField(bundleID: "com.apple.TextEdit", role: "AXTextArea", subrole: "AXSearchField"))
        #expect(!policy.allowsField(bundleID: "com.apple.Terminal", role: "AXTextArea", subrole: nil))
        #expect(!policy.allowsField(bundleID: "com.apple.Safari", role: "AXTextField", subrole: "AXSecureTextField"))
        #expect(!policy.allowsField(bundleID: "com.apple.Safari", role: "AXSecureTextField", subrole: nil))

        let sensitiveMetadata: [(placeholder: String?, title: String?, help: String?, description: String?)] = [
            ("Hasło", nil, nil, nil),
            ("Potwierdzenie hasła", nil, nil, nil),
            ("Klucz API", nil, nil, nil),
            ("Kod SMS", nil, nil, nil),
            (nil, "POTWIERDZENIE HASŁA", nil, nil),
            (nil, nil, "Wpisz hasło", nil),
            (nil, nil, "Card number", nil),
            ("Password", nil, nil, nil),
            ("PIN", nil, nil, nil),
            ("CVV", nil, nil, nil),
            (nil, nil, nil, "Potwierdzenie hasła"),
        ]
        for item in sensitiveMetadata {
            #expect(
                ExclusionPolicy.isSensitive(
                    role: "AXTextField",
                    subrole: nil,
                    placeholder: item.placeholder,
                    title: item.title,
                    help: item.help,
                    description: item.description
                ),
                "Expected sensitive metadata: \(item)"
            )
        }
        #expect(!ExclusionPolicy.isSensitive(role: "AXTextArea", subrole: nil, placeholder: "Napisz wiadomość"))
        #expect(!ExclusionPolicy.isSensitive(role: "AXTextField", subrole: nil, placeholder: "Wyszukaj"))

        let custom = ExclusionPolicy(excludedBundleIDs: ["com.example.*", "com.test.App"])
        #expect(custom.isAppExcluded("com.example.Editor"))
        #expect(custom.isAppExcluded("com.test.app"))
        #expect(!custom.isAppExcluded("com.apple.Terminal"))
        #expect(!custom.isAppExcluded("com.example"))
    }
}
