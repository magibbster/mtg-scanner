import Foundation

/// How a deck's cards are grouped on screen.
public enum DeckGrouping: String, Codable, CaseIterable, Sendable {
    case type = "Type", color = "Color", binder = "Binder"
}

/// How people sort cards by color.
public enum ColorPile: String, CaseIterable, Sendable {
    case white = "White", blue = "Blue", black = "Black", red = "Red", green = "Green"
    case multicolor = "Multicolor", colorless = "Colorless"

    public init(_ card: DeckCard) {
        let colors = card.shownColors
        self = switch colors.count > 1 ? nil : colors.first {
        case .white: .white
        case .blue: .blue
        case .black: .black
        case .red: .red
        case .green: .green
        case nil: colors.isEmpty ? .colorless : .multicolor
        }
    }
}

/// Where to get a card of a deck.
public enum CardPlace: Hashable, Sendable {
    /// Nil if the card isn't in a binder.
    case binder(UUID?)
    /// The user doesn't have it.
    case missing

    var key: String {
        switch self {
        case .binder(let id): id?.uuidString ?? "loose"
        case .missing: "missing"
        }
    }
}

/// Copies of a card for a deck that are kept together.
public struct DeckPiece: Identifiable, Hashable, Sendable {
    /// Its quantity is the number of these copies.
    public var card: DeckCard
    public var place: CardPlace
    public var setCode: String
    public var setName: String

    /// Stays the same while the copies stay where they are.
    public var id: String {
        "\(card.name)|\(place.key)|\(setCode)|\(card.quantity)"
    }
}

/// A card on the list, with everywhere its copies are. A card in two binders is on the list twice when grouped by binder.
public struct DeckPileRow: Identifiable, Hashable, Sendable {
    public var card: DeckCard
    public var pieces: [DeckPiece]
    public var id: String { pieces.map(\.id).joined(separator: "+") }
    /// The copies that the user has, which can be checked off.
    public var ids: Set<String> { Set(pieces.filter { $0.place != .missing }.map(\.id)) }
}

public struct DeckPile: Identifiable, Sendable {
    /// Also remembers whether it's closed.
    public var id: String
    public var title: String
    public var rows: [DeckPileRow]

    public var count: Int { rows.reduce(0) { $0 + $1.card.quantity } }
    /// How many of its copies can be checked off.
    public var ownedCount: Int { pieces.reduce(0) { $0 + $1.card.quantity } }

    public func checkedCount(in deck: Deck) -> Int {
        pieces.filter { deck.isChecked([$0.id]) }.reduce(0) { $0 + $1.card.quantity }
    }

    private var pieces: [DeckPiece] { rows.flatMap(\.pieces).filter { $0.place != .missing } }
}

extension Library {
    /// Where to get every card of a deck but the basic lands. Any printing will do. Each card comes from as few places as possible,
    /// and from the deck's own binders if they have it.
    public func pieces(of deck: Deck) -> [DeckPiece] {
        let names = Set(deck.cards.map(\.name)), pools = Set(pools(for: deck).map(\.id))
        let owned = Dictionary(grouping: entries.filter { names.contains($0.name) }, by: \.name)
        let binderNames = Dictionary(locations.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        return deck.cards.flatMap { card -> [DeckPiece] in
            var needed = card.quantity
            var pieces: [DeckPiece] = []
            func take(_ copies: Int, from place: CardPlace, set: (code: String, name: String)) {
                guard copies > 0 else { return }
                var part = card
                part.quantity = copies
                pieces.append(DeckPiece(card: part, place: place, setCode: set.code, setName: set.name))
                needed -= copies
            }
            let places = Dictionary(grouping: owned[card.name] ?? []) { location($0.locationID)?.id }
                .map { place, stacks in
                    (place: place, stacks: stacks, count: min(card.quantity, stacks.cardCount),
                     isPool: place.map(pools.contains) ?? false, name: place.flatMap { binderNames[$0] } ?? "")
                }
                .sorted { a, b in
                    if a.isPool != b.isPool { return a.isPool }
                    return a.count != b.count ? a.count > b.count : a.name < b.name
                }
            for place in places where needed > 0 {
                let sets = Dictionary(grouping: place.stacks, by: \.setCode)
                    .map { (code: $0.key, name: $0.value[0].setName, count: $0.value.cardCount) }
                    .sorted { ($1.count, $0.code) < ($0.count, $1.code) }
                for set in sets { take(min(needed, set.count), from: .binder(place.place), set: (set.code, set.name)) }
            }
            take(needed, from: .missing, set: ("", ""))
            return pieces
        }
    }

    /// The cards of a deck by color or by binder, with only those of one color or place if asked. Empty when grouped by type.
    public func piles(of deck: Deck, by grouping: DeckGrouping, color: ColorPile? = nil, place: CardPlace? = nil) -> [DeckPile] {
        let pieces = pieces(of: deck).filter {
            (color == nil || ColorPile($0.card) == color) && (place == nil || $0.place == place)
        }
        switch grouping {
        case .type: return []
        case .color:
            let groups = Dictionary(grouping: pieces) { ColorPile($0.card) }
            return ColorPile.allCases.compactMap { pile in
                groups[pile].map { DeckPile(id: "color \(pile.rawValue)", title: pile.rawValue, rows: rows($0)) }
            }
        case .binder:
            let groups = Dictionary(grouping: pieces, by: \.place)
            return places(in: pieces).compactMap { place in
                groups[place].map { found in
                    // In the order they're found in a box: by set, then color, then name.
                    let sorted = found.sorted { a, b in
                        if a.setCode != b.setCode { return (a.setName, a.setCode) < (b.setName, b.setCode) }
                        let (x, y) = (Self.colorOrder(a.card), Self.colorOrder(b.card))
                        return x != y ? x < y : a.card.name < b.card.name
                    }
                    return DeckPile(id: "place \(place.key)", title: name(of: place), rows: sorted.map { DeckPileRow(card: $0.card, pieces: [$0]) })
                }
            }
        }
    }

    /// The places that a deck's cards come from, in alphabetical order. Cards to buy are last.
    public func places(in pieces: [DeckPiece]) -> [CardPlace] {
        func order(_ place: CardPlace) -> Int {
            switch place {
            case .binder(let id): id == nil ? 1 : 0
            case .missing: 2
            }
        }
        return Set(pieces.map(\.place)).sorted { a, b in
            order(a) != order(b) ? order(a) < order(b) : name(of: a).localizedStandardCompare(name(of: b)) == .orderedAscending
        }
    }

    public func name(of place: CardPlace) -> String {
        switch place {
        case .binder(let id): location(id)?.name ?? "Not in a binder"
        case .missing: "Need to buy"
        }
    }

    /// One row for each card, with its pieces. Cards with the same colors are together.
    private func rows(_ pieces: [DeckPiece]) -> [DeckPileRow] {
        Dictionary(grouping: pieces, by: \.card.name).values.map { parts in
            var card = parts[0].card
            card.quantity = parts.reduce(0) { $0 + $1.card.quantity }
            return DeckPileRow(card: card, pieces: parts)
        }
        .sorted { a, b in
            let (x, y) = (Self.colorOrder(a.card), Self.colorOrder(b.card))
            return x != y ? x < y : a.card.name < b.card.name
        }
    }

    /// One color first, then two and so on, then colorless.
    private static func colorOrder(_ card: DeckCard) -> String {
        let places = card.shownColors.map { String(CardColor.allCases.firstIndex(of: $0)!) }
        return "\(places.isEmpty ? 9 : places.count)" + places.joined()
    }
}
