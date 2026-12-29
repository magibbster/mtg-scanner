import Foundation

/// One line of an imported file, before the card has been looked up.
public struct ImportRow: Equatable, Sendable {
    public var quantity = 1
    public var name: String?
    public var scryfallID: String?
    public var setCode: String?
    public var collectorNumber: String?
    public var finish = Finish.nonfoil
    public var condition = Condition.nearMint
    public var language = "en"
    public var notes = ""
    public var addedAt: Date?
    public var locationName: String?
    public var locationKind = Location.Kind.binder

    public init(name: String? = nil) {
        self.name = name
    }

    /// For telling the user which line had a problem.
    public var summary: String {
        [String(quantity), name ?? scryfallID ?? "Unnamed card", setCode.map { "(\($0.uppercased()))" }, collectorNumber]
            .compactMap { $0 }.joined(separator: " ")
    }
}

public struct ImportedCard: Equatable, Sendable {
    public var row: ImportRow
    public var card: ScryfallCard
    /// False if the file didn't pin down the printing, so Scryfall picked one.
    public var isExactPrinting: Bool

    public init(row: ImportRow, card: ScryfallCard, isExactPrinting: Bool) {
        self.row = row
        self.card = card
        self.isExactPrinting = isExactPrinting
    }
}

public struct ParsedImport: Equatable, Sendable {
    public var rows: [ImportRow] = []
    /// Lines that couldn't be understood.
    public var unreadable: [String] = []
}

public enum ImportError: LocalizedError, Equatable {
    case notText, noCards

    public var errorDescription: String? {
        switch self {
        case .notText: "This isn't a text or CSV file. If it's a spreadsheet, export it as CSV first."
        case .noCards: "No cards were found in this file."
        }
    }
}

/// Reads CSV files, whatever their column order, and plain text card lists.
public enum CollectionImporter {
    static let quantities = 1...9999

    public static func parse(_ data: Data) throws -> ParsedImport {
        let isUTF16 = data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF])
        guard let text = isUTF16 ? String(data: data, encoding: .utf16)
            : String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252),
            !text.contains("\0") else { throw ImportError.notText }
        let result = parse(text)
        if result.rows.isEmpty { throw ImportError.noCards }
        return result
    }

    static func parse(_ text: String) -> ParsedImport {
        let text = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        for delimiter: Character in [",", ";", "\t"] {
            var table = splitCSV(text, delimiter: delimiter)
            // Some apps put "sep=," above the header.
            if table.first?.first?.lowercased().hasPrefix("sep=") == true { table.removeFirst() }
            if let header = table.first, let columns = Columns(header) {
                return parse(table.dropFirst(), columns, delimiter)
            }
        }
        return parseList(text)
    }

    // MARK: CSV

    private struct Columns {
        var index: [String: Int] = [:]

        init?(_ header: [String]) {
            for (position, title) in header.enumerated() {
                let key = letters(title)
                if index[key] == nil { index[key] = position }
            }
            let hasCard = index["name"] != nil || index["cardname"] != nil || index["scryfallid"] != nil
            guard hasCard, header.count > 1 else { return nil }
        }

        /// The first non-empty value among columns that go by these names.
        func value(_ row: [String], _ titles: String...) -> String? {
            for title in titles {
                if let position = index[title], position < row.count {
                    let value = row[position].trimmingCharacters(in: .whitespacesAndNewlines)
                    if !value.isEmpty { return value }
                }
            }
            return nil
        }
    }

    private static func parse(_ table: ArraySlice<[String]>, _ columns: Columns, _ delimiter: Character) -> ParsedImport {
        var result = ParsedImport()
        let day = ISO8601DateFormatter()
        day.formatOptions = [.withFullDate]
        let time = CollectionExporter.dateTime

        for cells in table where cells.contains(where: { !$0.allSatisfy(\.isWhitespace) }) {
            var row = ImportRow(name: columns.value(cells, "name", "cardname"))
            row.scryfallID = columns.value(cells, "scryfallid").flatMap(UUID.init(uuidString:))?.uuidString.lowercased()
            let quantityText = columns.value(cells, "quantity", "count", "qty", "amount") ?? "1"
            guard row.name != nil || row.scryfallID != nil,
                  let quantity = Double(quantityText), let whole = Int(exactly: quantity), quantities.contains(whole) else {
                result.unreadable.append(cells.joined(separator: String(delimiter)))
                continue
            }
            row.quantity = whole
            // Some apps put the set's full name under "Edition" or "Set", which can't be used as a code.
            row.setCode = [columns.value(cells, "setcode", "editioncode"), columns.value(cells, "edition"), columns.value(cells, "set")]
                .compactMap { $0?.lowercased() }
                .first { (2...6).contains($0.count) && $0.allSatisfy { $0.isLetter || $0.isNumber } }
            row.collectorNumber = columns.value(cells, "collectornumber", "cardnumber", "number")
            row.finish = finish(columns.value(cells, "finish", "foil", "printing"))
            row.condition = condition(columns.value(cells, "condition"))
            row.language = CardLanguage.code(for: columns.value(cells, "language") ?? "en")
            row.notes = columns.value(cells, "notes") ?? ""
            row.addedAt = columns.value(cells, "dateadded").flatMap { time.date(from: $0) ?? day.date(from: $0) }
            row.locationName = columns.value(cells, "location", "bindername", "binder", "foldername", "folder", "deck")
            let kind = columns.value(cells, "locationtype", "bindertype")?.lowercased()
            row.locationKind = kind.flatMap(Location.Kind.init(rawValue:)) ?? .binder
            result.rows.append(row)
        }
        return result
    }

    private static func splitCSV(_ text: String, delimiter: Character) -> [[String]] {
        var rows: [[String]] = [], row: [String] = [], field = ""
        var isQuoted = false
        var characters = text.makeIterator()
        var next = characters.next()
        while let c = next {
            next = characters.next()
            if isQuoted {
                if c != "\"" {
                    field.append(c)
                } else if next == "\"" {
                    field.append(c)
                    next = characters.next()
                } else {
                    isQuoted = false
                }
            } else if c == "\"" && field.isEmpty {
                isQuoted = true
            } else if c == delimiter {
                row.append(field)
                field = ""
            } else if c == "\n" || c == "\r\n" || c == "\r" {
                rows.append(row + [field])
                row = []
                field = ""
            } else {
                field.append(c)
            }
        }
        if !field.isEmpty || !row.isEmpty { rows.append(row + [field]) }
        return rows
    }

    private static func letters(_ text: String) -> String {
        text.lowercased().filter(\.isLetter)
    }

    static func finish(_ text: String?) -> Finish {
        let value = (text ?? "").lowercased().filter { $0.isLetter || $0.isNumber }
        if value.contains("etched") { return .etched }
        if value.hasPrefix("non") { return .nonfoil }
        return value.contains("foil") || ["true", "yes", "1"].contains(value) ? .foil : .nonfoil
    }

    static func condition(_ text: String?) -> Condition {
        let value = letters(text ?? "")
        if value.contains("damaged") || ["poor", "dmg", "d", "po"].contains(value) { return .damaged }
        if value.contains("heav") || value == "hp" { return .heavilyPlayed }
        if value.contains("light") || value.contains("slight") || ["lp", "sp", "excellent", "ex"].contains(value) { return .lightlyPlayed }
        if value.contains("moderate") || ["mp", "played", "pl", "good", "gd"].contains(value) { return .moderatelyPlayed }
        return .nearMint
    }

    // MARK: Text lists

    private static let headings: Set<String> = ["deck", "main", "mainboard", "maindeck", "sideboard", "commander", "companion",
                                                "maybeboard", "about", "creatures", "lands", "spells"]

    /// Lines such as "2 Opt (DOM) 60 *F*", "2x Opt" or just "Opt".
    private static func parseList(_ text: String) -> ParsedImport {
        var result = ParsedImport()
        var isAfterAbout = false
        for line in text.split(whereSeparator: \.isNewline) {
            var line = line.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("//") || line.hasPrefix("#") { continue }
            if headings.contains(letters(line)) {
                isAfterAbout = letters(line) == "about"
                continue
            }
            // Magic Arena writes "About", then "Name <deck name>".
            if isAfterAbout && line.hasPrefix("Name ") { continue }
            if line.hasPrefix("SB:") { line = line.dropFirst(3).trimmingCharacters(in: .whitespaces) }

            let pattern = #/^(?:(\d+)\s*[xX]?\s+)?(.+?)(?:\s+[(\[]([A-Za-z0-9]{2,6})[)\]](?:\s+([^\s*]\S*))?)?(?:\s+\*([FfEe])\*)?$/#
            guard let match = line.wholeMatch(of: pattern), match.2.contains(where: \.isLetter) else {
                result.unreadable.append(line)
                continue
            }
            var row = ImportRow(name: String(match.2))
            if let digits = match.1 {
                guard let quantity = Int(digits), quantities.contains(quantity) else {
                    result.unreadable.append(line)
                    continue
                }
                row.quantity = quantity
            }
            row.setCode = match.3?.lowercased()
            row.collectorNumber = match.4.map(String.init)
            if let mark = match.5 { row.finish = mark.lowercased() == "f" ? .foil : .etched }
            result.rows.append(row)
        }
        return result
    }
}
