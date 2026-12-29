import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum ScryfallError: LocalizedError, Equatable {
    case notFound
    case server(Int)

    public var errorDescription: String? {
        switch self {
        case .notFound: "No matching card was found."
        case .server(429): "Scryfall is busy. Wait a minute and try again."
        case .server(let code): "Scryfall had a problem (error \(code)). Try again later."
        }
    }
}

/// How a scanned card was identified.
public enum ScanMatch: Sendable, Equatable {
    case exact(ScryfallCard)
    /// The name is known but not which printing. `likely` fits the small print, and is empty if that didn't help.
    case choosePrinting(likely: [ScryfallCard], others: [ScryfallCard])
}

/// Card data and prices from https://scryfall.com/docs/api. No account or key is needed.
public actor ScryfallClient {
    public typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    private struct List: Decodable {
        var data: [ScryfallCard]
        var hasMore: Bool?

        enum CodingKeys: String, CodingKey {
            case data
            case hasMore = "has_more"
        }
    }
    private struct Identifier: Encodable, Hashable {
        var id: String?
        var name: String?
        var set: String?
        var collectorNumber: String?

        enum CodingKeys: String, CodingKey {
            case id, name, set
            case collectorNumber = "collector_number"
        }
    }
    private struct IdentifierList: Encodable { var identifiers: [Identifier] }

    private let transport: Transport
    private let interval: TimeInterval
    private var nextRequestAt = Date.distantPast
    private var cards: [String: Task<ScryfallCard, Error>] = [:]

    /// `interval` spaces requests out, because Scryfall blocks apps that send them too quickly.
    public init(interval: TimeInterval = 0.5,
                transport: @escaping Transport = { try await URLSession.shared.data(for: $0) }) {
        self.interval = interval
        self.transport = transport
    }

    /// `titles` is all the text near the top of the card, and `smallPrint` all the text at the bottom.
    public func identify(_ reading: CardReading, titles: [String] = [], smallPrint: String = "", foil: Bool = false) async throws -> ScanMatch {
        // Names are usually among the longer pieces of text. Leave out repeats that differ by a misread letter.
        var names = [reading.name].compactMap { $0 }
        for title in titles.sorted(by: { $0.count > $1.count }) where title.filter(\.isLetter).count >= 3 {
            if !names.contains(where: { NameMatcher.isSame($0, title) }) { names.append(title) }
        }
        var unconfirmed: ScryfallCard?

        if let set = reading.setCode, let number = reading.collectorNumber {
            do {
                let card = try await self.card(set: set, number: number)
                // A misread digit gives a real but wrong card, so check it against the title or the artist.
                // Titles in other languages are compared with the name in that language, if Scryfall has it.
                let isEnglish = (reading.language ?? "en") == "en"
                if names.contains(where: { NameMatcher.matches($0, card) })
                    || PrintingMatcher.isArtist(of: card, in: NameMatcher.key(smallPrint)) {
                    return .exact(card)
                }
                if !isEnglish, await !isOtherCard(card, language: reading.language ?? "en", names: names) { return .exact(card) }
                unconfirmed = card
            } catch ScryfallError.notFound {
                // Fall back to the name.
            }
        }

        // The first is most likely the name. Check any others strictly, because they could be anything.
        for name in names.prefix(6) {
            do {
                let card: ScryfallCard = try await get("cards/named", ["fuzzy": name])
                guard name == reading.name || NameMatcher.matches(name, card) else { continue }
                return PrintingMatcher.match(try await printings(of: card.name), smallPrint: smallPrint,
                                             language: reading.language ?? "en", foil: foil)
            } catch ScryfallError.notFound {
                continue
            }
        }
        if let unconfirmed { return .choosePrinting(likely: [unconfirmed], others: []) }
        throw ScryfallError.notFound
    }

    /// The language to file a scanned card under. "EN" can be misread as another language, so if the title
    /// is the card's English name, it's an English card, unless the name is the same in both languages.
    public func language(of card: ScryfallCard, reading: CardReading, titles: [String] = []) async -> String {
        guard let language = reading.language, language != "en" else { return "en" }
        let names = [reading.name].compactMap { $0 } + titles
        guard names.contains(where: { NameMatcher.matches($0, card) }) else { return language }
        let printed = await printedNames(of: card, language: language)
        return names.contains { name in printed.contains { NameMatcher.isSame(name, $0) } } ? language : "en"
    }

    /// Whether the title is certainly not this card's. Only the Latin alphabet is read well enough to tell.
    private func isOtherCard(_ card: ScryfallCard, language: String, names: [String]) async -> Bool {
        guard ["es", "fr", "de", "it", "pt"].contains(language), !names.isEmpty else { return false }
        let printed = await printedNames(of: card, language: language)
        return !printed.isEmpty && !names.contains { name in printed.contains { NameMatcher.isSame(name, $0) } }
    }

    private func printedNames(of card: ScryfallCard, language: String) async -> [String] {
        let localized: ScryfallCard? = try? await get("cards/\(card.set)/\(card.collectorNumber)/\(language)")
        return localized?.printedNames ?? []
    }

    /// Finds the card for text such as "HOB 247", the set code and number at the bottom left of a card.
    /// Returns nil if the text isn't in that form or there is no such card.
    public func card(setAndNumber text: String) async throws -> ScryfallCard? {
        let pattern = #/\s*([A-Za-z0-9]{3,5})[\s#•\-\/]+0*([0-9]+[a-z]?)(?:\/[0-9]+)?\s*/#
        guard let match = text.wholeMatch(of: pattern) else { return nil }
        do {
            return try await card(set: String(match.1), number: String(match.2))
        } catch ScryfallError.notFound {
            return nil
        }
    }

    public func card(set: String, number: String) async throws -> ScryfallCard {
        let path = "cards/\(set.lowercased())/\(number)"
        if let started = cards[path] { return try await started.value }
        if cards.count >= 50 { cards = [:] }
        let lookup = Task { try await get(path) as ScryfallCard }
        cards[path] = lookup
        do {
            return try await lookup.value
        } catch {
            cards[path] = nil // so that it can be tried again
            throw error
        }
    }

    /// Starts looking a card up, so that the answer is there sooner if it turns out to be needed.
    public nonisolated func prepare(set: String, number: String) {
        Task { _ = try? await card(set: set, number: number) }
    }

    public func printings(of name: String) async throws -> [ScryfallCard] {
        // Basic lands have several pages.
        var result: [ScryfallCard] = []
        for page in 1...10 {
            let list = try await search("!\"\(name)\" game:paper", unique: "prints", order: "released", page: page)
            result += list.data
            if list.hasMore != true { break }
        }
        return result
    }

    /// Finds cards by part of their name. With a deck, only those that may go in it.
    public func search(name: String, for deck: Deck? = nil) async throws -> [ScryfallCard] {
        let words = name.replacingOccurrences(of: "\"", with: "")
        return try await search((["name:\"\(words)\" game:paper"] + Self.limits(for: deck)).joined(separator: " "), unique: "cards", order: "name").data
    }

    /// Popular cards that suit the deck, cheapest printing first, up to `maxPrice` each.
    public func suggestions(for deck: Deck, need: CardNeed?, maxPrice: Int?, currency: Currency) async throws -> [ScryfallCard] {
        var found: [ScryfallCard] = []
        let money = currency.rawValue.lowercased()
        var limits = Self.limits(for: deck)
        if deck.format != .commander, !deck.colors.isEmpty { limits.append("id<=\(deck.colors.sorted().joined().lowercased())") }
        limits += ["game:paper", "-t:land", "prefer:\(money)-low", "\(money)<=\(maxPrice ?? 100_000)"]
        for term in DeckHelper(deck).searches(need: need) {
            do {
                found += try await search(([term] + limits).joined(separator: " "), unique: "cards", order: "edhrec").data
            } catch ScryfallError.notFound {
                continue
            }
        }
        var names = Set<String>()
        return found.filter { names.insert($0.name).inserted }
    }

    static func limits(for deck: Deck?) -> [String] {
        guard let deck else { return [] }
        let identity = deck.commander?.facts.map { $0.colorIdentity.isEmpty ? "c" : $0.colorIdentity.joined().lowercased() }
        return [deck.format.scryfallName.map { "legal:\($0)" }, identity.map { "id<=\($0)" }].compactMap { $0 }
    }

    /// Current data for these Scryfall ids. Ids Scryfall no longer knows are left out.
    public func cards(ids: [String]) async throws -> [ScryfallCard] {
        try await cards(ids.map { Identifier(id: $0) })
    }

    /// Looks up the cards in an imported file. Rows with no match are returned in `missing`.
    /// `progress` is called with the number of rows still to do.
    public func resolve(_ rows: [ImportRow], progress: @Sendable (Int) async -> Void = { _ in })
        async throws -> (found: [ImportedCard], missing: [ImportRow]) {
        var matches: [Int: ImportedCard] = [:]
        var remaining = Array(rows.indices)

        // Try the most precise description first, and fall back to vaguer ones for what isn't found.
        for precision in 0..<4 {
            func identifier(_ row: ImportRow) -> Identifier? {
                switch precision {
                case 0: row.scryfallID.map { Identifier(id: $0) }
                case 1: row.setCode.flatMap { set in row.collectorNumber.map { Identifier(set: set, collectorNumber: $0) } }
                case 2: row.setCode.flatMap { set in row.name.map { Identifier(name: Self.frontName($0), set: set) } }
                default: row.name.map { Identifier(name: Self.frontName($0)) }
                }
            }
            // One lookup for rows that describe the same card.
            let wanted = Dictionary(grouping: remaining.filter { identifier(rows[$0]) != nil }) { identifier(rows[$0])! }
            let identifiers = wanted.keys.sorted { wanted[$0]![0] < wanted[$1]![0] }
            for start in stride(from: 0, to: identifiers.count, by: 75) {
                let batch = Array(identifiers[start..<min(start + 75, identifiers.count)])
                let index = Self.index(try await cards(batch))
                for identifier in batch {
                    guard let card = index[Self.key(identifier)] else { continue }
                    for row in wanted[identifier]! {
                        // Guard against numbers that mean a different card in another app.
                        if precision == 1, let name = rows[row].name, !NameMatcher.matches(name, card) { continue }
                        matches[row] = ImportedCard(row: rows[row], card: card, isExactPrinting: precision < 2)
                    }
                }
                await progress(rows.count - matches.count)
            }
            remaining.removeAll { matches[$0] != nil }
        }
        return (rows.indices.compactMap { matches[$0] }, remaining.map { rows[$0] })
    }

    /// Scryfall's bulk lookup knows two-part cards by the name of their first part.
    private static func frontName(_ name: String) -> String {
        name.components(separatedBy: "//")[0].trimmingCharacters(in: .whitespaces)
    }

    /// The reply doesn't say which card answers which identifier, so file each card under every
    /// identifier that could have asked for it.
    private static func index(_ cards: [ScryfallCard]) -> [String: ScryfallCard] {
        var index: [String: ScryfallCard] = [:]
        for card in cards {
            var identifiers = [Identifier(id: card.id), Identifier(set: card.set, collectorNumber: card.collectorNumber)]
            for name in [card.name, frontName(card.name)] + (card.faces ?? []).map(\.name) {
                identifiers += [Identifier(name: name, set: card.set), Identifier(name: name)]
            }
            for identifier in identifiers where index[key(identifier)] == nil { index[key(identifier)] = card }
        }
        return index
    }

    private static func key(_ identifier: Identifier) -> String {
        [identifier.id, identifier.name.map(NameMatcher.key), identifier.set, identifier.collectorNumber]
            .map { ($0 ?? "").lowercased() }.joined(separator: "|")
    }

    private func cards(_ identifiers: [Identifier]) async throws -> [ScryfallCard] {
        var result: [ScryfallCard] = []
        for start in stride(from: 0, to: identifiers.count, by: 75) {
            let batch = Array(identifiers[start..<min(start + 75, identifiers.count)])
            var request = URLRequest(url: Self.url("cards/collection", [:]))
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(IdentifierList(identifiers: batch))
            let list: List = try await send(request)
            result += list.data
        }
        return result
    }

    private func search(_ query: String, unique: String, order: String, page: Int = 1) async throws -> List {
        try await get("cards/search", ["q": query, "unique": unique, "order": order, "page": String(page)])
    }

    private func get<T: Decodable>(_ path: String, _ query: [String: String] = [:]) async throws -> T {
        try await send(URLRequest(url: Self.url(path, query)))
    }

    private static func url(_ path: String, _ query: [String: String]) -> URL {
        var parts = URLComponents(string: "https://api.scryfall.com")!
        parts.path = "/" + path
        if !query.isEmpty {
            parts.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
            // URLComponents leaves "+" alone, but servers read it as a space.
            parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        return parts.url!
    }

    private func send<T: Decodable>(_ original: URLRequest) async throws -> T {
        // Reserve a slot before waiting, so that overlapping calls queue up instead of firing together.
        let now = Date()
        let slot = max(now, nextRequestAt)
        nextRequestAt = slot.addingTimeInterval(interval)
        let wait = slot.timeIntervalSince(now)
        if wait > 0 { try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }

        var request = original
        // Scryfall rejects requests without these two headers.
        request.setValue("MTGScanner/1.0", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await transport(request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 404 { throw ScryfallError.notFound }
        guard status == 200 else { throw ScryfallError.server(status) }
        return try JSONDecoder().decode(T.self, from: data)
    }
}
