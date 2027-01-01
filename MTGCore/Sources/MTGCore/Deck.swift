import Foundation

public enum DeckFormat: String, Codable, CaseIterable, Sendable {
    case standard = "Standard"
    case commander = "Commander"
    case casual = "Casual"

    /// Built only from the packs opened at the event.
    case prerelease = "Prerelease"

    public var size: Int { self == .commander ? 100 : self == .prerelease ? 40 : 60 }
    /// Copies of one card, unless the card says otherwise.
    public var copyLimit: Int { self == .commander ? 1 : self == .prerelease ? CardFacts.unlimited : 4 }
    /// Nil if any card may be played.
    public var scryfallName: String? { self == .casual || self == .prerelease ? nil : rawValue.lowercased() }

    public var explanation: String {
        switch self {
        case .standard: "At least 60 cards from recent sets, with up to 4 copies of each."
        case .commander: "Exactly 100 different cards, led by a legendary creature. Cards must match its colors."
        case .casual: "At least 60 cards of any age, with up to 4 copies of each."
        case .prerelease: "At least 40 cards, all from the packs you open at the event, plus basic lands. Scan them into the binder this makes."
        }
    }
}

/// A card in a deck list. It says what the deck wants, not which physical card is used.
public struct DeckCard: Codable, Hashable, Identifiable, Sendable {
    public var id: String { name }
    public var name: String
    /// The printing shown.
    public var scryfallID: String
    public var typeLine: String
    public var manaValue: Double
    public var smallImage: URL?
    public var normalImage: URL?
    public var scryfallURI: URL?
    public var prices: CardPrices
    public var facts: CardFacts?
    public var quantity: Int

    public init(_ card: ScryfallCard, quantity: Int = 1) {
        self.init(CollectionEntry(card: card), quantity: quantity)
    }

    public init(_ entry: CollectionEntry, quantity: Int = 1) {
        name = entry.name
        scryfallID = entry.scryfallID
        typeLine = entry.typeLine
        manaValue = entry.manaValue
        smallImage = entry.smallImage
        normalImage = entry.normalImage
        scryfallURI = entry.scryfallURI
        prices = entry.prices
        facts = entry.facts
        self.quantity = quantity
    }

    var frontType: String { typeLine.components(separatedBy: " // ")[0] }
    public var isLand: Bool { frontType.contains("Land") }
    public var isBasic: Bool { BasicLand(rawValue: name) != nil }

    /// The cheapest finish, for a card that still has to be bought.
    public func price(in currency: Currency) -> Decimal? {
        Finish.allCases.compactMap { prices.price(for: $0, in: currency) }.min()
    }

    public func isLegal(in format: DeckFormat) -> Bool? {
        guard let name = format.scryfallName else { return true }
        return facts.map { $0.legalIn.contains(name) }
    }

    /// The colors needed to cast it. A symbol payable with either of two colors only counts if neither is needed anyway.
    public var castingColors: Set<String> {
        let symbols = manaSymbols
        var colors = Set(symbols.filter { $0.count == 1 }.flatMap { $0 })
        for symbol in symbols where colors.isDisjoint(with: symbol) { colors.formUnion(symbol) }
        return colors
    }

    /// Colors to show for the card, in the usual order.
    public var shownColors: [CardColor] {
        let colors = isLand ? Set(facts?.colorIdentity ?? []) : castingColors
        return CardColor.allCases.filter { colors.contains($0.rawValue) }
    }

    public func canBeCast(with colors: Set<String>) -> Bool {
        isLand ? fits(Array(colors)) : manaSymbols.allSatisfy { !colors.isDisjoint(with: $0) }
    }

    /// The colors that can pay each colored symbol in the cost, of the front side for two-part cards.
    var manaSymbols: [Set<String>] {
        let front = facts?.manaCost.components(separatedBy: " // ").first ?? ""
        return front.matches(of: #/\{([^}]+)\}/#).compactMap { match in
            let options = match.1.split(separator: "/").map(String.init)
            // Symbols like {2/W} and {G/P} can be paid without the color.
            guard options.allSatisfy({ "WUBRG".contains($0) }) else { return nil }
            return Set(options)
        }
    }

    /// Whether a land makes two or more of these colors, without a condition on what the mana is for.
    func makesSeveral(of colors: Set<String>) -> Bool {
        let text = facts?.text ?? ""
        return Set(facts?.colorIdentity ?? []).intersection(colors).count > 1
            || text.contains(#/[Aa]dd one mana of any color( in your commander's color identity)?\.(?! Spend)/#)
    }

    /// Whether every color on the card is among these.
    public func fits(_ identity: [String]) -> Bool {
        Set(facts?.colorIdentity ?? []).isSubset(of: identity)
    }
}

public enum BasicLand: String, Codable, CaseIterable, Sendable {
    case plains = "Plains", island = "Island", swamp = "Swamp", mountain = "Mountain", forest = "Forest", wastes = "Wastes"

    /// Nil for colorless mana.
    var color: String? {
        switch self {
        case .plains: "W"
        case .island: "U"
        case .swamp: "B"
        case .mountain: "R"
        case .forest: "G"
        case .wastes: nil
        }
    }
}

public enum DeckSection: String, CaseIterable, Sendable {
    case creatures = "Creatures", planeswalkers = "Planeswalkers", spells = "Instants and sorceries"
    case artifacts = "Artifacts", enchantments = "Enchantments", other = "Other cards", lands = "Special lands"

    public init(_ card: DeckCard) {
        let type = card.frontType
        self = type.contains("Land") ? .lands : type.contains("Creature") ? .creatures
            : type.contains("Planeswalker") ? .planeswalkers
            : type.contains("Instant") || type.contains("Sorcery") ? .spells
            : type.contains("Artifact") ? .artifacts : type.contains("Enchantment") ? .enchantments : .other
    }
}

/// The cards of one kind in a deck.
public struct DeckGroup: Identifiable, Sendable {
    public var section: DeckSection
    public var cards: [DeckCard]
    public var id: DeckSection { section }
    public var count: Int { cards.reduce(0) { $0 + $1.quantity } }

    /// Keeps the order within each kind.
    public static func groups(of cards: [DeckCard]) -> [DeckGroup] {
        let groups = Dictionary(grouping: cards, by: DeckSection.init)
        return DeckSection.allCases.compactMap { section in groups[section].map { DeckGroup(section: section, cards: $0) } }
    }
}

public struct BasicLandCount: Identifiable, Sendable {
    public var land: BasicLand
    public var count: Int
    public var id: BasicLand { land }
}

/// Something to fix before the deck can be played.
public struct DeckProblem: Hashable, Sendable {
    /// False if the deck is merely unfinished or unusual.
    public var isBroken: Bool
    public var text: String
}

public struct Deck: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var format: DeckFormat
    /// Everything but the basic lands, one item for each name.
    public private(set) var cards: [DeckCard]
    /// The name of the card that leads a Commander deck.
    public var commanderName: String?
    /// Cards that suggestions should work with, as they do with the commander.
    public var focusNames: Set<String>?
    /// Cards the user doesn't want to swap out.
    public var keptNames: Set<String>?
    /// The kinds of cards whose list is closed on screen.
    private var closedSections: Set<String>?
    /// How the cards are grouped on screen. Nil for by type.
    private var chosenGrouping: DeckGrouping?
    /// The copies the user has checked off while getting the cards out or putting them back.
    private var checked: Set<String>?
    /// Basic lands chosen by the user. Nil to work them out from the cards.
    public var chosenBasics: [String: Int]?
    /// Colors the user wants in a 60-card deck, besides those of its cards.
    public var chosenColors: Set<String>?
    /// The binders to build from, such as the one with the cards opened at a prerelease. Nil or empty to use the whole collection.
    public var poolIDs: Set<UUID>?
    private var ownedOnly: Bool?

    /// Whether only cards the user owns can be added. On unless turned off, and always for a prerelease.
    public var usesOnlyOwnedCards: Bool {
        get { format == .prerelease || ownedOnly ?? true }
        set { ownedOnly = newValue }
    }

    public init(name: String, format: DeckFormat, cards: [DeckCard] = []) {
        id = UUID()
        self.name = name
        self.format = format
        self.cards = []
        for card in cards { add(card, copies: card.quantity) }
    }

    public var commander: DeckCard? {
        format == .commander ? cards.first { $0.name == commanderName } : nil
    }

    /// The colors the deck can use. Empty if that isn't settled yet, or if it's colorless.
    public var colors: Set<String> {
        if let identity = commander?.facts?.colorIdentity { return Set(identity) }
        return (chosenColors ?? []).union(cardColors)
    }

    /// The colors that the cards so far need.
    public var cardColors: Set<String> {
        let spells = cards.filter { !$0.isLand }
        // A card with a choice of colors doesn't add one if the others already need one of them.
        let needed = Set(spells.flatMap(\.manaSymbols).filter { $0.count == 1 }.flatMap { $0 })
        return spells.reduce(needed.union(chosenColors ?? [])) { colors, card in
            card.canBeCast(with: colors) ? colors : colors.union(card.castingColors)
        }.subtracting((chosenColors ?? []).subtracting(needed))
    }

    /// Whether the card is allowed in this format and in the deck's colors.
    public func allows(_ card: DeckCard) -> Bool { allows(card, colors: colors) }

    /// Quicker for many cards. `colors` are the deck's.
    func allows(_ card: DeckCard, colors: Set<String>) -> Bool {
        guard card.isLegal(in: format) != false else { return false }
        if format == .commander { return commander?.facts.map { card.fits($0.colorIdentity) } ?? true }
        return colors.isEmpty || card.canBeCast(with: colors)
    }

    public func copyLimit(of card: DeckCard) -> Int { card.facts?.copyLimit ?? format.copyLimit }

    /// Whether another copy can be added, given the number owned.
    public func canAdd(_ card: DeckCard, owned: Int) -> Bool {
        let count = quantity(of: card.name)
        return count < copyLimit(of: card) && (!usesOnlyOwnedCards || count < owned)
    }

    /// Whether the deck is built around this card, because the user said so or it's the commander.
    public func isFocus(_ name: String) -> Bool {
        focusNames?.contains(name) == true || commander?.name == name
    }

    public func quantity(of name: String) -> Int {
        cards.first { $0.name == name }?.quantity ?? 0
    }

    /// Basic lands are worked out, so adding one changes nothing, unless the user chooses them.
    public mutating func add(_ card: DeckCard, copies: Int = 1) {
        guard copies > 0 else { return }
        if card.isBasic {
            if chosenBasics != nil { chosenBasics![card.name, default: 0] += copies }
        } else if let index = cards.firstIndex(where: { $0.name == card.name }) {
            cards[index].quantity += copies
        } else {
            var card = card
            card.quantity = copies
            cards.append(card)
        }
    }

    /// Takes the card out if the quantity is zero.
    public mutating func setQuantity(_ quantity: Int, of name: String) {
        guard let index = cards.firstIndex(where: { $0.name == name }) else { return }
        if quantity > 0 {
            cards[index].quantity = quantity
        } else {
            cards.remove(at: index)
            if commanderName == name { commanderName = nil }
            focusNames?.remove(name)
            keptNames?.remove(name)
            checked = checked?.filter { !$0.hasPrefix("\(name)|") }
        }
    }

    /// Takes out every card, with the choices that were about them. The name, format and binders stay.
    public mutating func clear() {
        cards = []
        commanderName = nil
        focusNames = nil
        keptNames = nil
        checked = nil
        chosenBasics = nil
        chosenColors = nil
    }

    /// Makes this card the commander, adding it if needed.
    public mutating func lead(with card: DeckCard) {
        if quantity(of: card.name) == 0 { add(card) }
        commanderName = card.name
    }

    mutating func updatePrices(from latest: [String: ScryfallCard]) {
        for index in cards.indices {
            guard let card = latest[cards[index].scryfallID] else { continue }
            cards[index].prices = card.prices
            cards[index].facts = card.facts ?? cards[index].facts
        }
    }

    /// Cards by kind, cheapest to cast first, without the commander.
    public var sections: [DeckGroup] {
        let leader = commander?.name
        return DeckGroup.groups(of: cards.filter { $0.name != leader }.sorted { ($0.manaValue, $0.name) < ($1.manaValue, $1.name) })
    }

    /// The names of all cards in the order they're listed, starting with the commander.
    public var namesInOrder: [String] {
        [commander?.name].compactMap { $0 } + sections.flatMap { $0.cards.map(\.name) }
    }

    /// Groups are known by the name of their type, or by the id of their pile.
    public func isClosed(_ group: String) -> Bool { closedSections?.contains(group) == true }

    public mutating func setClosed(_ isClosed: Bool, _ groups: [String]) {
        let closed = closedSections ?? []
        closedSections = isClosed ? closed.union(groups) : closed.subtracting(groups)
    }

    public var grouping: DeckGrouping {
        get { chosenGrouping ?? .type }
        set { chosenGrouping = newValue }
    }

    public var hasChecks: Bool { checked?.isEmpty == false }

    /// Whether all of these copies are checked off.
    public func isChecked(_ ids: Set<String>) -> Bool { !ids.isEmpty && ids.isSubset(of: checked ?? []) }

    public mutating func setChecked(_ isChecked: Bool, _ ids: Set<String>) {
        checked = isChecked ? (checked ?? []).union(ids) : checked?.subtracting(ids)
    }

    public mutating func clearChecks() { checked = nil }

    /// Trades copies of one card for another. Does nothing if the deck no longer has them.
    public mutating func apply(_ swap: Swap) {
        let count = quantity(of: swap.out.name)
        guard count >= swap.copies else { return }
        setQuantity(count - swap.copies, of: swap.out.name)
        add(swap.card, copies: swap.copies)
    }

    // MARK: Lands

    /// Whether a basic land can go, because there are more lands than suit the deck.
    public var hasLandToSpare: Bool { landCount > recommendedLands && !basics.isEmpty }

    /// Adds a card in place of a basic land.
    public mutating func addReplacingBasicLand(_ card: DeckCard) {
        // Worked out lands make room by themselves.
        if chosenBasics != nil, let most = basics.max(by: { $0.count < $1.count }) { chosenBasics![most.land.rawValue] = most.count - 1 }
        add(card)
    }

    private var spells: [DeckCard] { cards.filter { !$0.isLand } }
    private var specialLandCount: Int { cards.filter(\.isLand).reduce(0) { $0 + $1.quantity } }

    /// How many lands suit the deck, counting special ones. More expensive cards need more lands.
    public var recommendedLands: Int {
        let count = spells.reduce(0) { $0 + $1.quantity }
        let isCommander = format == .commander
        guard count >= 10 else { return isCommander ? 37 : format == .prerelease ? 17 : 24 } // too few cards to tell
        let average = spells.reduce(0) { $0 + $1.manaValue * Double($1.quantity) } / Double(count)
        // The usual 17 for 40 cards, or one more or less if the cards are expensive or cheap.
        if format == .prerelease { return average > 3.5 ? 18 : average < 2.4 ? 16 : 17 }
        // Frank Karsten's formulas, a little lower to allow for the other mana sources in most decks.
        return isCommander ? min(max(Int((28.6 + 3.13 * average).rounded()), 35), 39)
            : min(max(Int((19 + 1.9 * average).rounded()), 21), 26)
    }

    /// How many of each basic land the deck needs, in the order of the color wheel.
    public var basics: [BasicLandCount] {
        let counts = chosenBasics.map { chosen in BasicLand.allCases.map { ($0, chosen[$0.rawValue] ?? 0) } }
            ?? automaticBasics
        return counts.filter { $0.1 > 0 }.map { BasicLandCount(land: $0.0, count: $0.1) }
    }

    private var automaticBasics: [(BasicLand, Int)] {
        // A land or two more or less is fine if that makes the deck the right size.
        let room = format.size - spells.reduce(0) { $0 + $1.quantity }
        let total = max(0, (abs(room - recommendedLands) <= 2 ? room : recommendedLands) - specialLandCount)
        guard total > 0 else { return [] }
        var symbols: [String: Double] = [:]
        let deckColors = colors
        for card in spells {
            for symbol in card.manaSymbols {
                // A symbol payable with either of two colors counts half for each, if the deck has both.
                let useful = symbol.intersection(deckColors)
                for color in useful { symbols[color, default: 0] += Double(card.quantity) / Double(useful.count) }
            }
        }
        if symbols.isEmpty { for color in deckColors { symbols[color] = 1 } }
        let lands = BasicLand.allCases.filter { $0.color.map { symbols[$0] != nil } ?? false }
        guard !lands.isEmpty else {
            return commander?.facts?.colorIdentity.isEmpty == true ? [(.wastes, total)] : []
        }

        // Share them out by symbols. Every color gets one, and the largest fractions get what's left over.
        let sum = symbols.values.reduce(0, +)
        var shares = lands.map { land -> (land: BasicLand, count: Int, exact: Double) in
            let exact = Double(total) * symbols[land.color!]! / sum
            return (land, total >= lands.count ? max(1, Int(exact)) : Int(exact), exact)
        }
        while shares.reduce(0, { $0 + $1.count }) < total {
            let index = shares.indices.max { shares[$0].exact - Double(shares[$0].count) < shares[$1].exact - Double(shares[$1].count) }!
            shares[index].count += 1
        }
        while shares.reduce(0, { $0 + $1.count }) > total {
            let index = shares.indices.max { shares[$0].count < shares[$1].count }!
            shares[index].count -= 1
        }
        return shares.map { ($0.land, $0.count) }
    }

    public var landCount: Int { specialLandCount + basics.reduce(0) { $0 + $1.count } }
    public var cardCount: Int { cards.reduce(0) { $0 + $1.quantity } + basics.reduce(0) { $0 + $1.count } }

    /// How far the deck is below the usual size. Not a problem in itself, as some groups play smaller decks.
    public var missingCards: Int { max(0, format.size - cardCount) }

    // MARK: Rules

    /// What stops the deck from being played, and then what's worth a look.
    public var problems: [DeckProblem] {
        var broken: [String] = [], notes: [String] = []
        func list(_ cards: [DeckCard]) -> String {
            let names = cards.prefix(3).map(\.name).joined(separator: "; ")
            return cards.count > 3 ? "\(names) and \(cards.count - 3) more" : names
        }

        if format == .commander {
            if let commander {
                if commander.facts?.canBeCommander == false { broken.append("\(commander.name) can't be a commander.") }
                if let identity = commander.facts?.colorIdentity {
                    let wrong = cards.filter { !$0.fits(identity) }
                    if !wrong.isEmpty { broken.append("Not in your commander's colors: \(list(wrong)).") }
                }
            } else {
                notes.append("Choose a commander.")
            }
        }
        let illegal = cards.filter { $0.isLegal(in: format) == false }
        if !illegal.isEmpty { broken.append("Not allowed in \(format.rawValue): \(list(illegal)).") }
        let extra = cards.filter { $0.quantity > ($0.facts?.copyLimit ?? format.copyLimit) }
        if !extra.isEmpty { broken.append("Too many copies: \(list(extra)).") }

        let missing = format.size - cardCount
        if missing < 0 && format == .commander {
            broken.append("Take out \(-missing) \(missing == -1 ? "card" : "cards").")
        } else if missing < 0 {
            notes.append("\(-missing) over \(format.size) cards. That's allowed, but \(format.size) works best.")
        }
        if chosenBasics != nil && spells.reduce(0, { $0 + $1.quantity }) >= 10 {
            let suggested = Dictionary(uniqueKeysWithValues: automaticBasics.map { ($0.0, $0.1) })
            for land in BasicLand.allCases where (chosenBasics?[land.rawValue] ?? 0) * 2 < (suggested[land] ?? 0) {
                notes.append("You may need more \(land.rawValue). About \(suggested[land]!) would suit your cards.")
            }
            let difference = landCount - recommendedLands
            if abs(difference) > 3 {
                notes.append("\(landCount) lands is \(difference > 0 ? "a lot" : "low"). About \(recommendedLands) would suit this deck.")
            }
        }
        if cards.contains(where: { $0.facts == nil }) {
            notes.append("Some cards haven't been checked yet. Connect to the internet and update prices.")
        }
        return broken.map { DeckProblem(isBroken: true, text: $0) } + notes.map { DeckProblem(isBroken: false, text: $0) }
    }

    // MARK: Lists to share

    /// The whole deck, basic lands included, in the form most deck sites read.
    public var listText: String {
        var lines: [String] = []
        if let commander { lines += ["Commander", "1 \(commander.name)", ""] }
        lines.append("Deck")
        for group in sections { lines += group.cards.map { "\($0.quantity) \($0.name)" } }
        lines += basics.map { "\($0.count) \($0.land.rawValue)" }
        return lines.joined(separator: "\n") + "\n"
    }
}

/// Whether the user has the cards for a deck.
public struct Availability: Equatable, Sendable {
    public var owned = 0
    /// Copies to buy or borrow.
    public var missing = 0
}

extension Library {
    /// The binders a deck is built from, without any deleted since. Empty if it uses the whole collection.
    public func pools(for deck: Deck) -> [Location] {
        locations.filter { deck.poolIDs?.contains($0.id) == true }
    }

    /// The cards a deck may be built from: those in its binders, or all if it has none.
    public func cards(for deck: Deck) -> [CollectionEntry] {
        let pools = Set(pools(for: deck).map(\.id))
        return pools.isEmpty ? entries : entries.filter { $0.locationID.map(pools.contains) ?? false }
    }

    /// Gives a prerelease deck a new binder for the opened cards, unless it has one.
    public mutating func addPool(for id: UUID) {
        guard let deck = deck(id), deck.format == .prerelease, pools(for: deck).isEmpty else { return }
        let pool = addLocation(name: "\(deck.name) cards", kind: .binder)
        updateDeck(id) { $0.poolIDs = [pool] }
    }

    /// Keyed by card name. Any printing of a card will do, wherever it's kept.
    public func availability(for deck: Deck) -> [String: Availability] {
        let owned = Dictionary(entries.map { ($0.name, $0.quantity) }, uniquingKeysWith: +)
        var result: [String: Availability] = [:]
        for card in deck.cards {
            let have = owned[card.name] ?? 0
            result[card.name] = Availability(owned: have, missing: max(0, card.quantity - have))
        }
        return result
    }

    /// What to buy or borrow for a deck, basic lands included.
    public func shoppingText(for deck: Deck) -> String {
        let available = availability(for: deck)
        let cards = deck.cards.sorted { $0.name < $1.name }
            .compactMap { card in available[card.name].flatMap { $0.missing > 0 ? "\($0.missing) \(card.name)" : nil } }
        return (cards + deck.basics.map { "\($0.count) \($0.land.rawValue)" }).joined(separator: "\n") + "\n"
    }
}
