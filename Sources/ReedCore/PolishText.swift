import Foundation

/// Folds Polish letters that Unicode decomposition does not remove (notably ł) for search and metadata checks.
public enum PolishTextNormalizer {
    private static let replacements: [Character: Character] = [
        "ą": "a", "ć": "c", "ę": "e", "ł": "l", "ń": "n", "ó": "o", "ś": "s", "ź": "z", "ż": "z",
        "Ą": "A", "Ć": "C", "Ę": "E", "Ł": "L", "Ń": "N", "Ó": "O", "Ś": "S", "Ź": "Z", "Ż": "Z",
    ]

    public static func fold(_ text: String) -> String {
        let mapped = String(text.map { replacements[$0] ?? $0 })
        return
            mapped
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "pl_PL"))
            .lowercased()
    }
}
