import MTGCore
import SwiftUI

extension [CollectionEntry] {
    /// One deck card for each name, in alphabetical order, with the number owned. Basic lands are left out.
    var deckCards: [DeckCard] {
        Dictionary(grouping: self, by: \.name).values
            .map { stacks in DeckCard(stacks[0], quantity: stacks.reduce(0) { $0 + $1.quantity }) }
            .filter { !$0.isBasic }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

/// Adds cards the deck can use, grouped by type. Searching also finds cards the user doesn't own, if the deck allows them.
struct AddToDeckView: View {
    let deckID: UUID
    /// The type to show. Nil for all.
    @State var section: DeckSection?

    @Environment(CollectionStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var mine: [DeckCard] = []
    @State private var text = ""
    @State private var results: [DeckCard] = []
    @State private var message: String?
    @State private var isSearching = false
    @State private var reading: CardReading?

    var body: some View {
        NavigationStack {
            if let deck = store.library.deck(deckID) {
                let shown = mine.filter { matches($0) && deck.allows($0) }
                List {
                    Section {
                        DeckColorPicker(deck: deck)
                        Picker("Type", selection: $section) {
                            Text("All types").tag(DeckSection?.none)
                            ForEach(DeckSection.allCases, id: \.self) { Text($0.rawValue).tag(DeckSection?.some($0)) }
                        }
                        OwnedOnlyToggle(deck: deck)
                    } footer: {
                        Text(help(deck))
                    }
                    ForEach(DeckGroup.groups(of: shown)) { group in
                        Section(group.section.rawValue) {
                            ForEach(group.cards) { card in
                                AddCardRow(card: card, deck: deck, owned: card.quantity, onRead: {
                                    reading = CardReading(cards: DeckGroup.groups(of: shown).flatMap(\.cards), start: card.name)
                                })
                            }
                        }
                    }
                    if shown.isEmpty { Text(store.library.pools(for: deck).isEmpty ? "None of your cards match." : "No cards in the binders you chose match.").foregroundStyle(.secondary) }
                    if !deck.usesOnlyOwnedCards { others(deck) }
                }
                .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Card name")
                .autocorrectionDisabled()
                .task(id: "\(deck.usesOnlyOwnedCards) \(text)") { await search(deck) }
                .navigationTitle("\(deck.cardCount) of \(deck.format.size) cards")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
                .sheet(item: $reading) { CardReadingView(reading: $0) }
            }
        }
        .onAppear { mine = store.library.deck(deckID).map(store.library.cards)?.deckCards ?? [] }
    }

    private func help(_ deck: Deck) -> String {
        if deck.format == .commander {
            return deck.commander == nil ? "" : "Only cards in your commander's colors are shown."
        }
        return deck.colors.isEmpty ? "Tap the colors you want, or just add a card. After that, only cards that match are shown."
            : "Only cards in these colors are shown, and colorless ones. Tap a dot to add another color."
    }

    @ViewBuilder private func others(_ deck: Deck) -> some View {
        let owned = Set(store.entries.map(\.name))
        let cards = results.filter { !owned.contains($0.name) && deck.allows($0) && (section == nil || DeckSection($0) == section) }
        Section("Cards you don't own") {
            ForEach(cards) { card in
                AddCardRow(card: card, deck: deck, owned: 0, onRead: { reading = CardReading(cards: cards, start: card.name) })
            }
            if isSearching {
                ProgressView().frame(maxWidth: .infinity)
            } else if cards.isEmpty {
                Text(message ?? (text.count < 2 ? "Search for a name to see them." : "No others match.")).foregroundStyle(.secondary)
            }
        }
    }

    private func matches(_ card: DeckCard) -> Bool {
        (section == nil || DeckSection(card) == section)
            && (text.isEmpty || card.name.range(of: text, options: [.caseInsensitive, .diacriticInsensitive]) != nil)
    }

    private func search(_ deck: Deck) async {
        message = nil
        results = []
        let name = text.trimmingCharacters(in: .whitespaces)
        guard !deck.usesOnlyOwnedCards, name.count >= 2 else { return isSearching = false }
        isSearching = true
        do {
            // Wait for a pause in typing. Another keystroke cancels this task.
            try await Task.sleep(for: .milliseconds(400))
            let found = try await store.client.search(name: name, for: deck)
            guard !Task.isCancelled else { return }
            results = found.map { DeckCard($0) }.filter { !$0.isBasic }
        } catch {
            guard !Task.isCancelled else { return }
            message = error.localizedDescription
        }
        isSearching = false
    }
}

/// A card that can be added to a deck. The plus button stops at the number allowed. Tapping the card shows it bigger.
struct AddCardRow: View {
    let card: DeckCard
    let deck: Deck
    let owned: Int
    var reasons: [String] = []
    /// What the plus button does instead of adding a copy.
    var onAdd: (() -> Void)?
    let onRead: () -> Void

    @Environment(CollectionStore.self) private var store
    @AppStorage("currency") private var currency = Currency.usd

    var body: some View {
        let count = deck.quantity(of: card.name)
        HStack(spacing: 12) {
            Button(action: onRead) { description }
                .buttonStyle(.plain)
                .accessibilityHint("Shows the card bigger")
            if count > 0 {
                Button("Take one out", systemImage: "minus.circle") { edit { $0.setQuantity(count - 1, of: card.name) } }
                Text("\(count)").monospacedDigit().accessibilityLabel("\(count) in the deck")
            }
            Button("Add \(card.name)", systemImage: "plus.circle.fill") { if let onAdd { onAdd() } else { edit { $0.add(card) } } }
                .disabled(!deck.canAdd(card, owned: owned))
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .imageScale(.large)
    }

    private var description: some View {
        HStack(spacing: 12) {
            ReadableThumbnail(url: card.smallImage)
            VStack(alignment: .leading, spacing: 3) {
                Text(card.name).font(.headline)
                HStack(spacing: 6) {
                    ColorDots(colors: card.shownColors)
                    if !card.isLand { Text("Cost \(Int(card.manaValue))") }
                    if owned > 0 { Text(store.library.pools(for: deck).isEmpty ? "Own \(owned)" : "\(owned) in binder") } else { PriceText(price: card.price(in: currency), currency: currency) }
                }
                .font(.caption).foregroundStyle(.secondary)
                if owned > 0, let binder = store.library.whereabouts(of: card.name) { BinderLabel(text: binder) }
                ForEach(reasons, id: \.self) { Text($0).font(.caption) }
            }
            Spacer(minLength: 0)
        }
        .imageScale(.medium)
        .contentShape(Rectangle())
    }

    private func edit(_ change: (inout Deck) -> Void) { store.edit { $0.updateDeck(deck.id, change) } }
}

/// The user's legendary creatures, with those that suit most of their cards first.
struct CommanderPicker: View {
    let deckID: UUID

    private enum Order: String, CaseIterable {
        case matching = "Most matching cards", name = "Name", color = "Color", cost = "Mana cost"
        case popularity = "Popularity", price = "Price"
    }

    private struct Choice: Identifiable {
        let card: DeckCard
        /// How many of the user's other cards match its colors.
        let fitting: Int
        var id: String { card.name }
    }

    @Environment(CollectionStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @AppStorage("commanderOrder") private var order = Order.matching
    @AppStorage("currency") private var currency = Currency.usd
    @State private var choices: [Choice] = []
    @State private var text = ""
    @State private var reading: CardReading?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(shown) { choice in
                        let card = choice.card
                        HStack(spacing: 12) {
                            Button { reading = CardReading(cards: shown.map(\.card), start: card.name) } label: {
                                ReadableThumbnail(url: card.smallImage).contentShape(Rectangle())
                            }
                            .accessibilityLabel("Show the card bigger")
                            Button {
                                store.edit { $0.updateDeck(deckID) { $0.lead(with: card) } }
                                dismiss()
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(card.name).font(.headline)
                                        HStack(spacing: 6) {
                                            ColorDots(colors: colors(card), size: 14)
                                            Text(card.typeLine).lineLimit(1)
                                        }
                                        .font(.caption).foregroundStyle(.secondary)
                                        Text(detail(choice)).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .contentShape(Rectangle())
                                .accessibilityElement(children: .combine)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    if !shown.isEmpty { Text("Sorted by \(order.rawValue.lowercased())") }
                } footer: {
                    Text("Tap a picture to read the card, or a name to choose it. To use one you don't own, turn off “Only cards I own” while adding cards, search for it, add it, then tap it in the deck and choose “Make this the commander”.")
                }
            }
            .overlay {
                if choices.isEmpty {
                    ContentUnavailableView("No commanders found", systemImage: "crown",
                                           description: Text("None of your cards can be a commander. If you've just updated the app, choose Update prices in your collection first."))
                } else if shown.isEmpty {
                    ContentUnavailableView.search(text: text)
                }
            }
            .navigationTitle("Choose a commander")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Name or type")
            .autocorrectionDisabled()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("Sort", systemImage: "arrow.up.arrow.down") {
                        Picker("Sort by", selection: $order) { ForEach(Order.allCases, id: \.self) { Text($0.rawValue) } }
                    }
                }
            }
            .onAppear(perform: load)
            .sheet(item: $reading) { CardReadingView(reading: $0) }
        }
    }

    private func load() {
        let usable = store.library.deck(deckID).map(store.library.cards) ?? []
        let cards = usable.deckCards.filter { $0.isLegal(in: .commander) == true }
        choices = cards.filter { $0.facts?.canBeCommander == true }
            .map { card in
                Choice(card: card, fitting: cards.filter { !$0.isLand && $0.name != card.name && $0.fits(card.facts?.colorIdentity ?? []) }.count)
            }
    }

    private func colors(_ card: DeckCard) -> [CardColor] { Set(card.facts?.colorIdentity ?? []).cardColors }

    private func detail(_ choice: Choice) -> String {
        switch order {
        case .cost: "Costs \(Int(choice.card.manaValue)) mana"
        case .price: choice.card.price(in: currency)?.formatted(.currency(code: currency.rawValue)) ?? "No price"
        case .popularity: choice.card.facts?.popularity.map { "Number \($0.formatted()) of all cards in Commander decks" } ?? "Not ranked yet"
        default: "\(choice.fitting) of your other cards match its colors"
        }
    }

    private var shown: [Choice] {
        let words = text.trimmingCharacters(in: .whitespaces)
        let found = choices.filter {
            words.isEmpty || "\($0.card.name) \($0.card.typeLine)".range(of: words, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
        // They start out in alphabetical order, which decides between equals.
        func sorted<Key: Comparable>(_ key: (Choice) -> Key) -> [Choice] {
            found.enumerated().map { (key($0.element), $0.offset, $0.element) }.sorted { ($0.0, $0.1) < ($1.0, $1.1) }.map(\.2)
        }
        switch order {
        case .matching: return sorted { -$0.fitting }
        case .name: return found
        case .color:
            // One color first, then two, and so on, with the same colors together.
            return sorted { choice in
                let places = colors(choice.card).map { String(CardColor.allCases.firstIndex(of: $0)!) }
                return "\(places.count) \(places.joined())"
            }
        case .cost: return sorted(\.card.manaValue)
        case .popularity: return sorted { $0.card.facts?.popularity ?? .max }
        case .price: return sorted { -($0.card.price(in: currency) ?? -1) }
        }
    }
}
