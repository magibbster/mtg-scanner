import Foundation

/// A binder, a place where cards are physically kept. Before version 2.0, a deck was one too.
public struct Location: Codable, Identifiable, Hashable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case binder, deck

        public var label: String { self == .binder ? "Binder" : "Deck" }
    }

    public var id: UUID
    public var name: String
    public var kind: Kind

    public init(id: UUID = UUID(), name: String, kind: Kind) {
        self.id = id
        self.name = name
        self.kind = kind
    }
}

/// Everything the app saves: the cards, and the binders and decks they are kept in.
public struct Library: Codable, Equatable, Sendable {
    public var entries: [CollectionEntry]
    public private(set) var locations: [Location]
    public private(set) var decks: [Deck]
    /// Where cards go if no other binder is chosen.
    private var defaultBinderID: UUID?

    public init(entries: [CollectionEntry] = [], locations: [Location] = [], decks: [Deck] = []) {
        self.entries = entries
        self.locations = locations
        self.decks = decks
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        entries = try values.decode([CollectionEntry].self, forKey: .entries)
        locations = try values.decode([Location].self, forKey: .locations)
        decks = try values.decodeIfPresent([Deck].self, forKey: .decks) ?? [] // new in version 2.0
        defaultBinderID = try values.decodeIfPresent(UUID.self, forKey: .defaultBinderID) // new in version 2.7
    }

    // MARK: Decks

    public func deck(_ id: UUID) -> Deck? { decks.first { $0.id == id } }

    @discardableResult
    public mutating func addDeck(_ deck: Deck) -> UUID {
        var deck = deck
        deck.id = UUID()
        deck.name = freeDeckName(deck.name, except: nil)
        deck.clearChecks()
        decks.append(deck)
        return deck.id
    }

    public mutating func updateDeck(_ id: UUID, _ edit: (inout Deck) -> Void) {
        guard let index = decks.firstIndex(where: { $0.id == id }) else { return }
        edit(&decks[index])
        decks[index].name = freeDeckName(decks[index].name, except: id)
    }

    /// Deletes the list. The cards stay in the collection.
    public mutating func deleteDeck(_ id: UUID) { decks.removeAll { $0.id == id } }

    private func freeDeckName(_ wanted: String, except id: UUID?) -> String {
        let taken = decks.filter { $0.id != id }.map { $0.name.lowercased() }
        let trimmed = wanted.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = trimmed.isEmpty ? "New deck" : trimmed
        return ([base] + (2...(taken.count + 2)).map { "\(base) \($0)" }).first { !taken.contains($0.lowercased()) }!
    }

    /// A deck list with every card in a binder, including its basic lands. Picks the commander if only one card can be it.
    public func deck(from binder: Location, format: DeckFormat) -> Deck {
        let kept = entries(in: binder.id).map { DeckCard($0, quantity: $0.quantity) }
        var deck = Deck(name: binder.name, format: format, cards: kept)
        // Without basic lands in the binder, they are worked out as usual.
        let basics = Dictionary(kept.filter(\.isBasic).map { ($0.name, $0.quantity) }, uniquingKeysWith: +)
        if !basics.isEmpty { deck.chosenBasics = basics }
        if format == .commander {
            let leaders = deck.cards.filter { leader in
                leader.facts?.canBeCommander == true && deck.cards.allSatisfy { $0.fits(leader.facts?.colorIdentity ?? []) }
            }
            if leaders.count == 1 { deck.commanderName = leaders[0].name }
        }
        if format == .prerelease { deck.poolIDs = [binder.id] }
        return deck
    }

    /// The format that the cards in a binder look like.
    public func likelyFormat(of binder: Location) -> DeckFormat {
        let kept = entries(in: binder.id)
        if kept.cardCount > 90 { return .commander }
        return kept.allSatisfy { DeckCard($0).isLegal(in: .standard) == true } ? .standard : .casual
    }

    /// Turns decks that were places into deck lists, with the cards that were kept in them.
    public mutating func convertDeckLocations() {
        for location in locations where location.kind == .deck {
            let isCommander = entries(in: location.id).cardCount > 90
            addDeck(deck(from: location, format: isCommander ? .commander : .casual))
            deleteLocation(location.id)
        }
    }

    public mutating func updatePrices(from cards: [ScryfallCard], now: Date = Date()) {
        entries.updatePrices(from: cards, now: now)
        let latest = Dictionary(cards.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
        for index in decks.indices { decks[index].updatePrices(from: latest) }
    }

    public func location(_ id: UUID?) -> Location? {
        id.flatMap { id in locations.first { $0.id == id } }
    }

    /// Which binders hold copies of a card, such as "Wolves", or "1 in Wolves, 2 in Trades, 1 loose". Nil if none do.
    public func whereabouts(of name: String) -> String? {
        var counts: [UUID?: Int] = [:]
        for entry in entries where entry.name == name { counts[location(entry.locationID)?.id, default: 0] += entry.quantity }
        let binders = locations.filter { counts[$0.id] != nil }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        guard !binders.isEmpty else { return nil }
        if counts.count == 1 { return binders[0].name }
        return (binders.map { "\(counts[$0.id]!) in \($0.name)" } + (counts[nil].map { ["\($0) loose"] } ?? [])).joined(separator: ", ")
    }

    public func entries(in location: UUID) -> [CollectionEntry] {
        entries.filter { $0.locationID == location }
    }

    /// Adds a card, stacking it with identical ones kept in the same place. Returns the stack's id.
    @discardableResult
    public mutating func add(_ entry: CollectionEntry) -> UUID {
        var entry = entry
        entry.locationID = place(entry.locationID) // the place may have been deleted meanwhile
        return entries.add(entry)
    }

    // MARK: The default binder

    public var defaultBinder: Location? { location(defaultBinderID) }

    /// Makes sure there is a default binder, and puts the cards that aren't in a binder in it.
    public mutating func setUpDefaultBinder() {
        if defaultBinder == nil {
            let name = "Main binder"
            defaultBinderID = find(name, kind: .binder)?.id ?? addLocation(name: name, kind: .binder)
        }
        move(Set(entries.filter { location($0.locationID) == nil }.map(\.id)), to: nil)
    }

    public mutating func setDefaultBinder(_ id: UUID) {
        if location(id) != nil { defaultBinderID = id }
    }

    /// The place itself, or the default binder if there's no such place.
    private func place(_ id: UUID?) -> UUID? { location(id)?.id ?? defaultBinder?.id }

    // MARK: Binders and decks

    /// Adds a binder or deck. A name already in use gets a number, so that names stay distinct in exported files.
    @discardableResult
    public mutating func addLocation(name: String, kind: Location.Kind) -> UUID {
        let location = Location(name: freeName(name, kind: kind, except: nil), kind: kind)
        locations.append(location)
        return location.id
    }

    public mutating func renameLocation(_ id: UUID, to name: String) {
        guard let index = locations.firstIndex(where: { $0.id == id }) else { return }
        locations[index].name = freeName(name, kind: locations[index].kind, except: id)
    }

    /// Deletes a binder or deck. Its cards stay in the collection, in the default binder, which can't be deleted.
    public mutating func deleteLocation(_ id: UUID) {
        guard id != defaultBinder?.id else { return }
        move(Set(entries(in: id).map(\.id)), to: nil)
        locations.removeAll { $0.id == id }
    }

    private func freeName(_ wanted: String, kind: Location.Kind, except id: UUID?) -> String {
        let trimmed = wanted.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = trimmed.isEmpty ? "New \(kind.rawValue)" : trimmed
        var name = base
        var number = 2
        while let taken = find(name, kind: kind), taken.id != id {
            name = "\(base) \(number)"
            number += 1
        }
        return name
    }

    private func find(_ name: String, kind: Location.Kind) -> Location? {
        locations.first { $0.kind == kind && $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    // MARK: Moving cards

    /// Moves whole stacks to a binder or deck, or to the default binder if `destination` is nil.
    public mutating func move(_ ids: Set<UUID>, to destination: UUID?) {
        let destination = place(destination)
        change(ids.subtracting(entries.filter { $0.locationID == destination }.map(\.id))) { $0.locationID = destination }
    }

    /// Saves an edited stack. If it now matches another one, such as after switching it to foil, that
    /// one is combined into it. The edited stack keeps its id, so it can stay open on screen.
    public mutating func update(_ entry: CollectionEntry) {
        guard let index = entries.firstIndex(where: { $0.id == entry.id }) else { return }
        let isRestacked = entries[index].stackKey != entry.stackKey
        entries[index] = entry
        guard isRestacked else { return }
        let key = entry.stackKey
        let isTwin = { (other: CollectionEntry) in other.id != entry.id && other.stackKey == key }
        for twin in entries.filter(isTwin) { entries[index].absorb(twin) }
        entries.removeAll(where: isTwin)
    }

    /// Changes the finish, condition or language of some copies in a stack. They become a stack of their
    /// own, or join one they now match.
    public mutating func change(_ id: UUID, copies: Int, finish: Finish, condition: Condition, language: String) {
        guard copies > 0, let index = entries.firstIndex(where: { $0.id == id }) else { return }
        var changed = entries[index]
        changed.finish = finish
        changed.condition = condition
        changed.language = language
        guard changed.stackKey != entries[index].stackKey else { return }
        if copies >= changed.quantity { return update(changed) }
        entries[index].quantity -= copies
        changed.id = UUID()
        changed.quantity = copies
        add(changed)
    }

    /// Combines identical stacks, which earlier versions could leave behind.
    public mutating func combineIdenticalStacks() {
        let all = entries
        entries = []
        entries.add(contentsOf: all)
    }

    /// Changes several stacks at once. Stacks that become identical are combined.
    public mutating func change(_ ids: Set<UUID>, _ edit: (inout CollectionEntry) -> Void) {
        var changed = entries.filter { ids.contains($0.id) }
        for index in changed.indices { edit(&changed[index]) }
        entries.removeAll { ids.contains($0.id) }
        entries.add(contentsOf: changed)
    }

    /// Moves some copies out of a stack, leaving the rest where they are.
    public mutating func move(_ id: UUID, copies: Int, to destination: UUID?) {
        let destination = place(destination)
        guard copies > 0, let index = entries.firstIndex(where: { $0.id == id }),
              entries[index].locationID != destination else { return }
        var moved = entries[index]
        moved.locationID = destination
        if copies < moved.quantity {
            entries[index].quantity -= copies
            moved.quantity = copies
            moved.id = UUID()
        } else {
            entries.remove(at: index)
        }
        add(moved)
    }

    /// Moves the copies that a deck uses of these cards. Copies already there count, and those in the default binder go first.
    public mutating func move(_ names: Set<String>, of deck: Deck, to destination: UUID?) {
        let destination = place(destination)
        let isLoose = { [defaultID = defaultBinder?.id] (stack: CollectionEntry) in stack.locationID == nil || stack.locationID == defaultID }
        for name in names {
            let stacks = entries.filter { $0.name == name }
            var needed = deck.quantity(of: name) - stacks.filter { $0.locationID == destination }.cardCount
            let others = stacks.filter { $0.locationID != destination }
            for stack in others.filter(isLoose) + others.filter({ !isLoose($0) }) where needed > 0 {
                let copies = min(needed, stack.quantity)
                move(stack.id, copies: copies, to: destination)
                needed -= copies
            }
        }
    }

    // MARK: Importing

    /// Adds looked-up cards. Binders and decks named in the file are created if needed; cards
    /// without one go to `destination`.
    public mutating func add(_ items: [ImportedCard], to destination: UUID?, replacingAll: Bool = false, now: Date = Date()) {
        if replacingAll { entries = [] }
        let destination = place(destination)
        let imported = items.map { item in
            let row = item.row
            var entry = CollectionEntry(card: item.card, quantity: row.quantity, finish: row.finish,
                                        condition: row.condition, language: row.language, now: now)
            entry.notes = row.notes
            entry.addedAt = row.addedAt ?? now
            if let name = row.locationName {
                entry.locationID = find(name, kind: row.locationKind)?.id ?? addLocation(name: name, kind: row.locationKind)
            } else {
                entry.locationID = destination
            }
            return entry
        }
        entries.add(contentsOf: imported)
    }
}
