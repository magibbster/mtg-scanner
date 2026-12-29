import Foundation

/// One line of recognised text. `x` and `y` are its centre within the card: 0,0 top left to 1,1 bottom right.
public struct TextLine: Hashable, Sendable {
    public var text: String
    public var x: Double
    public var y: Double

    public init(_ text: String, x: Double, y: Double) {
        self.text = text
        self.x = x
        self.y = y
    }
}

/// What could be read off a card in one look.
public struct CardReading: Equatable, Sendable {
    public var name: String?
    public var setCode: String?
    public var collectorNumber: String?
    /// Scryfall language code.
    public var language: String?

    public init(name: String? = nil, setCode: String? = nil, collectorNumber: String? = nil, language: String? = nil) {
        self.name = name
        self.setCode = setCode
        self.collectorNumber = collectorNumber
        self.language = language
    }

    /// Set and number together identify one exact printing.
    public var identifiesPrinting: Bool { setCode != nil && collectorNumber != nil }
}

public enum CardTextParser {
    public static func parse(_ lines: [TextLine]) -> CardReading {
        // Collector details sit bottom left. Staying left avoids reading power/toughness as a number.
        var reading = parse(smallPrint: smallPrint(in: lines))
        reading.name = name(in: lines)
        return reading
    }

    /// The text at the bottom left of the card.
    public static func smallPrint(in lines: [TextLine]) -> String {
        lines.filter { $0.y > 0.86 && $0.x < 0.65 }
            .sorted { ($0.y, $0.x) < ($1.y, $1.x) }
            .map(\.text)
            .joined(separator: "\n")
    }

    /// Finds set, number and language in the text at the bottom of a card.
    public static func parse(smallPrint: String) -> CardReading {
        var reading = CardReading()
        let footer = smallPrint.uppercased()

        var isToken = false
        if let match = footer.firstMatch(of: #/\b(\d{1,4})\s*\/\s*\d{2,4}\b/#) {
            // "123/281 R", used until 2023
            reading.collectorNumber = trimZeros(match.1)
            isToken = footer.contains(#/\b\d{1,4}\s*\/\s*\d{2,4}\s*T\b/#)
        } else if let match = footer.firstMatch(of: #/\b([CURMLSTP])\s?(\d{4})\b/#) {
            // "R 0123", used since 2023
            reading.collectorNumber = trimZeros(match.2)
            isToken = match.1 == "T"
        }

        // "MOM • EN". The separator is often misread, or dropped when it is a foil star.
        if let match = footer.firstMatch(of: #/\b([A-Z0-9]{3,4})(?:[ \t]*[^A-Z0-9\s][ \t]*|[ \t]+)(EN|SP|ES|FR|DE|IT|PT|JP|JA|KR|KO|RU|CS|CT|PH)\b/#) {
            // Tokens print the parent set's code, but Scryfall files them under "t" + code.
            reading.setCode = (isToken ? "t" : "") + match.1.lowercased()
            reading.language = CardLanguage.printed[String(match.2)]
        }
        return reading
    }

    /// The longest text in the top part of the card.
    static func name(in lines: [TextLine], above bottom: Double = 0.14) -> String? {
        lines.filter { $0.y < bottom && $0.x < 0.75 }
            .map { (line: $0, text: cleanName($0.text)) }
            .filter { $0.text.filter(\.isLetter).count >= 3 }
            .max { $0.text.count < $1.text.count }?
            .text
    }

    /// Drops mana symbols, which are read as stray digits and punctuation at the end of the title.
    private static func cleanName(_ text: String) -> String {
        var words = text.split(whereSeparator: \.isWhitespace)
        while words.count > 1, let last = words.last, !last.contains(where: \.isLetter) { words.removeLast() }
        return words.joined(separator: " ")
    }

    private static func trimZeros(_ digits: Substring) -> String {
        let trimmed = digits.drop { $0 == "0" }
        return trimmed.isEmpty ? "0" : String(trimmed)
    }
}

public enum NameMatcher {
    /// Whether two readings are the same name, allowing for a few misread letters: one in five, and at
    /// least one. Many cards have similar names ("Llanowar Elves", "Llanowar Envoy"), so no looser.
    /// Ignores case, accents and punctuation.
    public static func isSame(_ a: String, _ b: String) -> Bool {
        let x = normalize(a), y = normalize(b)
        guard !x.isEmpty, !y.isEmpty else { return false }
        return distance(x, y) <= max(1, max(x.count, y.count) / 5)
    }

    /// Compares with the full name and, for two-part cards, each part.
    public static func matches(_ read: String, _ card: ScryfallCard) -> Bool {
        ([card.name] + (card.faces ?? []).map(\.name)).contains { isSame(read, $0) }
    }

    /// Levenshtein distance: the number of letters to change, add or remove.
    private static func distance(_ x: [Character], _ y: [Character]) -> Int {
        var row = Array(0...y.count)
        for i in 1...x.count {
            var diagonal = row[0]
            row[0] = i
            for j in 1...y.count {
                let substitution = diagonal + (x[i - 1] == y[j - 1] ? 0 : 1)
                diagonal = row[j]
                row[j] = min(substitution, row[j] + 1, row[j - 1] + 1)
            }
        }
        return row[y.count]
    }

    /// The same for names that differ only in case, accents or punctuation.
    static func key(_ name: String) -> String { String(normalize(name)) }

    private static func normalize(_ name: String) -> [Character] {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).filter { $0.isLetter || $0.isNumber }
    }
}
