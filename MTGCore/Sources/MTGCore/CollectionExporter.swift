import Foundation

public enum ExportFormat: String, CaseIterable, Identifiable, Sendable {
    case backup = "Full backup"
    case spreadsheet = "Spreadsheet (CSV)"
    case moxfield = "Moxfield-style CSV"
    case decklist = "Text list"

    public var id: String { rawValue }
    public var fileExtension: String { self == .decklist ? "txt" : self == .backup ? "json" : "csv" }

    public var explanation: String {
        switch self {
        case .backup: "Everything in the app: your cards, binders and deck lists. Import it to get them all back. Only this app can read it."
        case .spreadsheet: "Every detail of your cards, including prices and binders, but not your deck lists. Opens in Numbers, Excel or Google Sheets, and can be imported again."
        case .moxfield: "Uses Moxfield's column names, for importing into deck and collection sites."
        case .decklist: "One card per line, such as “2 Opt (DOM) 60”. Good for messages and deck builders."
        }
    }
}

public enum CollectionExporter {
    public static func export(_ entries: [CollectionEntry], as format: ExportFormat, currency: Currency,
                              locations: [Location] = []) -> String {
        let entries = sorted(entries)
        switch format {
        case .backup:
            return backup(Library(entries: entries, locations: locations))
        case .spreadsheet:
            let places = Dictionary(locations.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let day = ISO8601DateFormatter()
            day.formatOptions = [.withFullDate]
            let time = dateTime
            return csv(
                header: ["Quantity", "Name", "Set Code", "Set Name", "Collector Number", "Rarity", "Type",
                         "Mana Value", "Colors", "Finish", "Condition", "Language", "Unit Price", "Total Price",
                         "Currency", "Prices Updated", "Date Added", "Notes", "Location", "Location Type", "Scryfall ID"],
                rows: entries.map { e in
                    let place = e.locationID.flatMap { places[$0] }
                    return [String(e.quantity), e.name, e.setCode.uppercased(), e.setName, e.collectorNumber, e.rarity,
                     e.typeLine, e.manaValue.formattedPlain, e.colors.joined(), e.finish.rawValue,
                     e.condition.rawValue, e.language,
                     e.unitPrice(in: currency).map { "\($0)" } ?? "",
                     e.totalPrice(in: currency).map { "\($0)" } ?? "",
                     currency.rawValue, day.string(from: e.pricesUpdatedAt), time.string(from: e.addedAt),
                     e.notes, place?.name ?? "", place?.kind.rawValue ?? "", e.scryfallID]
                })
        case .moxfield:
            return csv(
                header: ["Count", "Name", "Edition", "Condition", "Language", "Foil", "Collector Number"],
                rows: entries.map { e in
                    [String(e.quantity), e.name, e.setCode, e.condition.rawValue,
                     CardLanguage.name(for: e.language), e.finish == .nonfoil ? "" : e.finish.rawValue,
                     e.collectorNumber]
                })
        case .decklist:
            return entries.map { e in
                let suffix = switch e.finish {
                case .nonfoil: ""
                case .foil: " *F*"
                case .etched: " *E*"
                }
                return "\(e.quantity) \(e.name) (\(e.setCode.uppercased())) \(e.collectorNumber)\(suffix)\n"
            }.joined()
        }
    }

    public static func backup(_ library: Library) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(library)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    /// By name, like a sorted pile of cards, and then by set and number.
    private static func sorted(_ entries: [CollectionEntry]) -> [CollectionEntry] {
        entries.sorted { a, b in
            for (x, y) in [(a.name, b.name), (a.setCode, b.setCode), (a.collectorNumber, b.collectorNumber)] {
                let order = x.compare(y, options: [.caseInsensitive, .diacriticInsensitive, .numeric])
                if order != .orderedSame { return order == .orderedAscending }
            }
            return a.addedAt < b.addedAt
        }
    }

    /// "2026-12-28 14:05:33" in the phone's time zone, which spreadsheets understand.
    static var dateTime: ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withFullDate, .withTime, .withColonSeparatorInTime, .withSpaceBetweenDateAndTime]
        formatter.timeZone = .current
        return formatter
    }

    /// A new name for every export: it has the time in it, and a number if that isn't enough.
    public static func fileName(_ title: String, format: ExportFormat, now: Date = Date(), isTaken: (String) -> Bool) -> String {
        let safeTitle = title.components(separatedBy: CharacterSet(charactersIn: "/:\\")).joined(separator: "-")
        // Windows doesn't allow colons in file names.
        let base = "\(safeTitle) \(dateTime.string(from: now).replacingOccurrences(of: ":", with: "."))"
        var name = "\(base).\(format.fileExtension)"
        var number = 2
        while isTaken(name) {
            name = "\(base) (\(number)).\(format.fileExtension)"
            number += 1
        }
        return name
    }

    private static func csv(header: [String], rows: [[String]]) -> String {
        ([header] + rows).map { $0.map(quote).joined(separator: ",") + "\r\n" }.joined()
    }

    private static func quote(_ field: String) -> String {
        let special = CharacterSet(charactersIn: ",\"\r\n")
        guard field.rangeOfCharacter(from: special) != nil else { return field }
        return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}

private extension Double {
    /// Mana values are whole numbers apart from a few joke cards.
    var formattedPlain: String { self == rounded() ? String(Int(self)) : String(self) }
}
