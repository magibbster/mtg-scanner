import Foundation

public enum CardLanguage {
    /// Scryfall language code and English name.
    public static let all: [(code: String, name: String)] = [
        ("en", "English"), ("es", "Spanish"), ("fr", "French"), ("de", "German"), ("it", "Italian"),
        ("pt", "Portuguese"), ("ja", "Japanese"), ("ko", "Korean"), ("ru", "Russian"),
        ("zhs", "Simplified Chinese"), ("zht", "Traditional Chinese"), ("ph", "Phyrexian"),
    ]

    public static func name(for code: String) -> String {
        all.first { $0.code == code }?.name ?? code
    }

    /// Accepts a code or an English name. Anything unknown counts as English.
    static func code(for text: String) -> String {
        let value = text.lowercased()
        if let match = all.first(where: { $0.code == value || $0.name.lowercased() == value }) { return match.code }
        if value.contains("simplified") { return "zhs" }
        if value.contains("traditional") { return "zht" }
        return printed[text.uppercased()] ?? "en"
    }

    /// The code printed at the bottom of a card, mapped to Scryfall's code.
    static let printed: [String: String] = [
        "EN": "en", "SP": "es", "ES": "es", "FR": "fr", "DE": "de", "IT": "it", "PT": "pt",
        "JP": "ja", "JA": "ja", "KR": "ko", "KO": "ko", "RU": "ru", "CS": "zhs", "CT": "zht", "PH": "ph",
    ]
}
