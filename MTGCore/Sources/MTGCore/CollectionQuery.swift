import Foundation

public enum SortField: String, CaseIterable, Sendable {
    case dateAdded = "Date added"
    case name = "Name"
    case price = "Price"
    case manaValue = "Mana value"
    case rarity = "Rarity"
    case set = "Set"
    case quantity = "Quantity"
    case commander = "Commanders first"

    /// The direction people usually want first: newest, priciest, rarest; but A to Z.
    public var defaultAscending: Bool {
        switch self {
        case .name, .set, .manaValue, .commander: true
        case .dateAdded, .price, .rarity, .quantity: false
        }
    }
}

/// Search text, filters and sort order for the collection list.
public struct CollectionQuery: Equatable, Sendable {
    public static let rarityOrder = ["common", "uncommon", "rare", "mythic", "special", "bonus"]
    public static let cardTypes = ["Creature", "Instant", "Sorcery", "Artifact", "Enchantment",
                                   "Planeswalker", "Land", "Battle"]

    public var searchText = ""
    /// Matches cards that have any of these colours.
    public var colors: Set<CardColor> = []
    public var includeColorless = false
    public var rarities: Set<String> = []
    public var types: Set<String> = []
    public var setCodes: Set<String> = []
    public var finishes: Set<Finish> = []
    public var conditions: Set<Condition> = []
    /// Scryfall language codes.
    public var languages: Set<String> = []
    /// Matches cards kept in any of these places. Nil stands for cards that aren't in a binder or deck.
    public var locations: Set<UUID?> = []
    public var minPrice: Decimal?
    public var maxPrice: Decimal?
    public var sort: SortField = .dateAdded
    public var ascending = false

    public init() {}

    public var activeFilterCount: Int {
        [!colors.isEmpty || includeColorless, !rarities.isEmpty, !types.isEmpty, !setCodes.isEmpty,
         !finishes.isEmpty, !conditions.isEmpty, !languages.isEmpty, !locations.isEmpty, minPrice != nil || maxPrice != nil]
            .filter { $0 }.count
    }

    public mutating func clearFilters() {
        var cleared = CollectionQuery()
        cleared.searchText = searchText
        cleared.sort = sort
        cleared.ascending = ascending
        self = cleared
    }

    public func apply(to entries: [CollectionEntry], currency: Currency) -> [CollectionEntry] {
        let matching = entries.filter { matches($0, currency: currency) }
        if sort == .price {
            // Unpriced cards go last in either direction; they are unknown, not cheap.
            let priced = matching.map { (entry: $0, price: $0.unitPrice(in: currency)) }
            return priced.sorted { a, b in
                switch (a.price, b.price) {
                case let (x?, y?) where x != y: ascending ? x < y : x > y
                case (_?, nil): true
                case (nil, _?): false
                default: Self.tieBreak(a.entry, b.entry)
                }
            }.map(\.entry)
        }
        return matching.sorted { a, b in
            // Commanders stay first in either direction. The direction is for the names.
            if sort == .commander, a.canBeCommander != b.canBeCommander { return a.canBeCommander }
            return switch compare(a, b) {
            case .orderedSame: Self.tieBreak(a, b)
            case .orderedAscending: ascending
            case .orderedDescending: !ascending
            }
        }
    }

    func matches(_ entry: CollectionEntry, currency: Currency) -> Bool {
        let text = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty {
            let haystacks = [entry.name, entry.setName, entry.setCode, entry.typeLine, entry.notes]
            let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
            guard haystacks.contains(where: { $0.range(of: text, options: options) != nil }) else { return false }
        }
        if !colors.isEmpty || includeColorless {
            let hasColor = colors.contains { entry.colors.contains($0.rawValue) }
            guard hasColor || (includeColorless && entry.colors.isEmpty) else { return false }
        }
        if !rarities.isEmpty && !rarities.contains(entry.rarity) { return false }
        if !types.isEmpty && !types.contains(where: entry.typeLine.contains) { return false }
        if !setCodes.isEmpty && !setCodes.contains(entry.setCode) { return false }
        if !finishes.isEmpty && !finishes.contains(entry.finish) { return false }
        if !conditions.isEmpty && !conditions.contains(entry.condition) { return false }
        if !languages.isEmpty && !languages.contains(entry.language) { return false }
        if !locations.isEmpty && !locations.contains(entry.locationID) { return false }
        if minPrice != nil || maxPrice != nil {
            guard let price = entry.unitPrice(in: currency) else { return false }
            if let minPrice, price < minPrice { return false }
            if let maxPrice, price > maxPrice { return false }
        }
        return true
    }

    private func compare(_ a: CollectionEntry, _ b: CollectionEntry) -> ComparisonResult {
        func order<T: Comparable>(_ x: T, _ y: T) -> ComparisonResult {
            x == y ? .orderedSame : (x < y ? .orderedAscending : .orderedDescending)
        }
        switch sort {
        case .name, .commander: return a.name.caseInsensitiveCompare(b.name)
        case .dateAdded: return order(a.addedAt, b.addedAt)
        case .manaValue: return order(a.manaValue, b.manaValue)
        case .quantity: return order(a.quantity, b.quantity)
        case .rarity: return order(Self.rank(a.rarity), Self.rank(b.rarity))
        case .set:
            let bySet = a.setName.caseInsensitiveCompare(b.setName)
            return bySet != .orderedSame ? bySet
                : a.collectorNumber.compare(b.collectorNumber, options: .numeric)
        case .price: return .orderedSame // handled in apply
        }
    }

    private static func rank(_ rarity: String) -> Int {
        rarityOrder.firstIndex(of: rarity) ?? rarityOrder.count
    }

    private static func tieBreak(_ a: CollectionEntry, _ b: CollectionEntry) -> Bool {
        let byName = a.name.caseInsensitiveCompare(b.name)
        return byName == .orderedSame ? a.id.uuidString < b.id.uuidString : byName == .orderedAscending
    }
}

extension CollectionEntry {
    public var canBeCommander: Bool { facts?.canBeCommander == true }
}
