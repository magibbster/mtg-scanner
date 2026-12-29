import Foundation

public enum Finish: String, Codable, CaseIterable, Sendable {
    case nonfoil, foil, etched

    public var label: String {
        switch self {
        case .nonfoil: "Regular"
        case .foil: "Foil"
        case .etched: "Etched foil"
        }
    }
}

public enum Condition: String, Codable, CaseIterable, Sendable {
    case nearMint = "Near Mint"
    case lightlyPlayed = "Lightly Played"
    case moderatelyPlayed = "Moderately Played"
    case heavilyPlayed = "Heavily Played"
    case damaged = "Damaged"
}

public enum Currency: String, Codable, CaseIterable, Sendable {
    case usd = "USD"
    case eur = "EUR"
}

public enum CardColor: String, Codable, CaseIterable, Sendable {
    case white = "W", blue = "U", black = "B", red = "R", green = "G"

    public var label: String {
        switch self {
        case .white: "White"
        case .blue: "Blue"
        case .black: "Black"
        case .red: "Red"
        case .green: "Green"
        }
    }
}

/// A stack of identical cards the user owns.
public struct CollectionEntry: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var scryfallID: String
    public var name: String
    public var setCode: String
    public var setName: String
    public var collectorNumber: String
    public var rarity: String
    public var typeLine: String
    public var manaValue: Double
    public var colors: [String]
    public var availableFinishes: [Finish]
    public var smallImage: URL?
    public var normalImage: URL?
    public var scryfallURI: URL?
    public var prices: CardPrices
    public var pricesUpdatedAt: Date
    /// Nil for cards saved before version 2.0 until their prices are next updated.
    public var facts: CardFacts?

    public var quantity: Int
    public var finish: Finish
    public var condition: Condition
    public var language: String
    public var notes: String
    public var addedAt: Date
    /// The binder or deck it is kept in, if any.
    public var locationID: UUID?

    public init(card: ScryfallCard, quantity: Int = 1, finish: Finish = .nonfoil,
                condition: Condition = .nearMint, language: String = "en",
                locationID: UUID? = nil, now: Date = Date()) {
        id = UUID()
        scryfallID = card.id
        name = card.name
        setCode = card.set
        setName = card.setName
        collectorNumber = card.collectorNumber
        rarity = card.rarity
        typeLine = card.typeLine ?? ""
        manaValue = card.manaValue ?? 0
        colors = card.allColors
        availableFinishes = card.availableFinishes
        smallImage = card.smallImage
        normalImage = card.normalImage
        scryfallURI = card.scryfallURI
        prices = card.prices
        pricesUpdatedAt = now
        facts = card.facts
        self.quantity = quantity
        self.finish = card.finish(preferring: finish)
        self.condition = condition
        self.language = language
        notes = ""
        addedAt = now
        self.locationID = locationID
    }

    public func unitPrice(in currency: Currency) -> Decimal? {
        prices.price(for: finish, in: currency)
    }

    public func totalPrice(in currency: Currency) -> Decimal? {
        unitPrice(in: currency).map { $0 * Decimal(quantity) }
    }

    struct StackKey: Hashable {
        var scryfallID: String
        var finish: Finish
        var condition: Condition
        var language: String
        var locationID: UUID?
    }

    /// Equal for interchangeable physical cards kept in the same place.
    var stackKey: StackKey {
        StackKey(scryfallID: scryfallID, finish: finish, condition: condition, language: language, locationID: locationID)
    }

    mutating func absorb(_ other: CollectionEntry) {
        quantity += other.quantity
        if !other.notes.isEmpty && !notes.contains(other.notes) {
            notes += (notes.isEmpty ? "" : "\n") + other.notes
        }
    }
}

extension Array where Element == CollectionEntry {
    /// Adds to an existing identical stack if there is one. Returns the id of the stack used.
    @discardableResult
    public mutating func add(_ entry: CollectionEntry) -> UUID {
        let key = entry.stackKey
        if let index = firstIndex(where: { $0.stackKey == key }) {
            self[index].absorb(entry)
            return self[index].id
        }
        append(entry)
        return entry.id
    }

    /// The same as adding one by one, but fast enough for thousands of cards.
    mutating func add(contentsOf added: [CollectionEntry]) {
        var stacks = Dictionary(enumerated().map { ($1.stackKey, $0) }, uniquingKeysWith: { first, _ in first })
        for entry in added {
            if let index = stacks[entry.stackKey] {
                self[index].absorb(entry)
            } else {
                stacks[entry.stackKey] = count
                append(entry)
            }
        }
    }

    public var cardCount: Int { reduce(0) { $0 + $1.quantity } }

    /// Different cards by name, whatever their set or finish.
    public var uniqueCount: Int { Set<String>(lazy.map(\.name)).count }

    public func totalValue(in currency: Currency) -> Decimal {
        reduce(0) { $0 + ($1.totalPrice(in: currency) ?? 0) }
    }

    public func unpricedCount(in currency: Currency) -> Int {
        filter { $0.unitPrice(in: currency) == nil }.cardCount
    }

    public mutating func updatePrices(from cards: [ScryfallCard], now: Date = Date()) {
        let latest = Dictionary(cards.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
        for index in indices {
            guard let card = latest[self[index].scryfallID] else { continue }
            self[index].prices = card.prices
            self[index].facts = card.facts ?? self[index].facts
            self[index].pricesUpdatedAt = now
        }
    }
}
