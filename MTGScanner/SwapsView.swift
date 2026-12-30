import MTGCore
import SwiftUI

/// Cards to take out of a deck, each with a better one to put in.
struct SwapsView: View {
    let deckID: UUID

    /// Everything the list depends on.
    private struct Request: Equatable {
        var deck: Deck
        var shop: [String]
    }
    private struct ShopRequest: Equatable {
        var isOn: Bool
        var maxPrice: Int
    }

    @Environment(CollectionStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @AppStorage("currency") private var currency = Currency.usd
    @AppStorage("suggestionPrice") private var maxPrice = 2
    @State private var includesShop = false
    @State private var shop: [DeckCard] = []
    @State private var shopMessage: String?
    @State private var isShopping = false
    /// Nil until worked out.
    @State private var swaps: [Swap]?
    /// The deck before each swap.
    @State private var history: [Deck] = []
    @State private var gaps: [DeckHelper.Gap] = []
    @State private var comparison: SwapComparison?
    @State private var shopping: ShoppingFor?

    private struct ShoppingFor: Identifiable {
        let need: CardNeed
        /// Whether to start with cards to buy rather than the user's own.
        let toBuy: Bool
        var id: CardNeed { need }
    }

    var body: some View {
        NavigationStack {
            if let deck = store.library.deck(deckID) {
                List {
                    if deck.format == .commander && deck.commander == nil {
                        Text("Choose a commander first. The swaps are based on it.")
                    } else {
                        options(deck)
                        if let last = history.last {
                            Button("Undo the last swap", systemImage: "arrow.uturn.backward") {
                                history.removeLast()
                                store.edit {
                                    $0.updateDeck(deckID) { deck in
                                        let kept = deck.keptNames
                                        deck = last
                                        deck.keptNames = kept
                                    }
                                }
                            }
                        }
                        results(deck)
                        unfixed(deck)
                        kept(deck)
                    }
                }
                .navigationTitle("Suggested swaps")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
                .sheet(item: $comparison) { SwapComparisonView(comparison: $0) }
                .sheet(item: $shopping) { SuggestionsView(deckID: deckID, need: $0.need, startsWithCardsToBuy: $0.toBuy) }
                .task(id: Request(deck: deck, shop: shop.map(\.name))) { await findSwaps(deck) }
                .task(id: ShopRequest(isOn: includesShop, maxPrice: maxPrice)) { await goShopping(deck) }
            }
        }
    }

    @ViewBuilder private func options(_ deck: Deck) -> some View {
        Section {
            // A prerelease deck can only use the cards that were opened.
            if deck.format != .prerelease { Toggle("Include cards to buy", isOn: $includesShop) }
            if includesShop { PricePicker(maxPrice: $maxPrice) }
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text("Your commander and cards you're building around always stay.")
                if deck.missingCards > 0 { Text("This deck isn't full yet. Add cards first with Suggest cards.") }
                if let shopMessage { Text(shopMessage) }
            }
        }
    }

    @ViewBuilder private func results(_ deck: Deck) -> some View {
        if let swaps, !isShopping {
            ForEach(swaps) { swap in
                Section {
                    SwapRow(side: .out(swap)) { comparison = SwapComparison(swap: swap, showsNew: false) }
                    SwapRow(side: .new(swap)) { comparison = SwapComparison(swap: swap, showsNew: true) }
                    HStack {
                        Button("Swap") {
                            history.append(deck)
                            self.swaps?.removeAll { $0.id == swap.id }
                            store.edit { $0.updateDeck(deckID) { $0.apply(swap) } }
                        }
                        .buttonStyle(.borderedProminent)
                        .accessibilityLabel("Swap \(swap.out.name) for \(swap.card.name)")
                        Spacer()
                        Button("Keep my card") {
                            store.edit { $0.updateDeck(deckID) { $0.keptNames = ($0.keptNames ?? []).union([swap.out.name]) } }
                        }
                        .buttonStyle(.bordered)
                        .accessibilityLabel("Keep \(swap.out.name)")
                    }
                }
            }
            if swaps.isEmpty {
                Section {
                    Text(includesShop ? "No swap would make this deck clearly stronger."
                        : "None of your other cards would make this deck clearly stronger. It's already using your best ones.").foregroundStyle(.secondary)
                }
            }
        } else {
            ProgressView().frame(maxWidth: .infinity)
        }
    }

    /// What the swaps don't help with, usually because the user doesn't own a good enough card.
    @ViewBuilder private func unfixed(_ deck: Deck) -> some View {
        if swaps != nil, !isShopping, !gaps.isEmpty {
            Section {
                ForEach(gaps, id: \.self) { gap in
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(gap.need.label)
                            Text(gap.hasCards ? "You have cards for this, but putting them in wouldn't make the deck stronger overall." : "You don't have another card for this.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        let buys = !gap.hasCards && deck.format != .prerelease
                        if gap.hasCards || buys {
                            Button(buys ? "See cards to buy" : "See your cards") {
                                // Undoing an earlier swap would also undo what's added there.
                                history = []
                                if buys { store.edit { $0.updateDeck(deckID) { $0.usesOnlyOwnedCards = false } } }
                                shopping = ShoppingFor(need: gap.need, toBuy: buys)
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("\(buys ? "See cards to buy" : "See your cards"): \(gap.need.label)")
                        }
                    }
                }
            } header: {
                Text("Still low or weak")
            }
        }
    }

    @ViewBuilder private func kept(_ deck: Deck) -> some View {
        let names = (deck.keptNames ?? []).filter { deck.quantity(of: $0) > 0 }.sorted()
        if !names.isEmpty {
            Section {
                ForEach(names, id: \.self) { name in
                    HStack {
                        Text(name)
                        Spacer()
                        Button("Allow swaps") { store.edit { $0.updateDeck(deckID) { _ = $0.keptNames?.remove(name) } } }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Allow swaps for \(name)")
                    }
                }
            } header: {
                Text("Cards you're keeping")
            }
        }
    }

    private func findSwaps(_ deck: Deck) async {
        let mine = store.library.cards(for: deck).deckCards
        // Cards owned but kept in other binders aren't for sale.
        let names = Set(store.entries.map(\.name))
        let shop = self.shop.filter { !names.contains($0.name) }
        let result = await Task.detached {
            let helper = DeckHelper(deck)
            let swaps = helper.swaps(from: mine, toBuy: shop, limit: 40)
            return (Array(swaps.prefix(10)), helper.gaps(after: swaps, cards: mine))
        }.value
        guard !Task.isCancelled else { return }
        (swaps, gaps) = result
    }

    private func goShopping(_ deck: Deck) async {
        shopMessage = nil
        guard includesShop else {
            shop = []
            return isShopping = false
        }
        isShopping = true
        do {
            let found = try await store.client.suggestions(for: deck, need: nil, maxPrice: maxPrice == 0 ? nil : maxPrice, currency: currency)
            guard !Task.isCancelled else { return }
            shop = found.map { DeckCard($0, quantity: deck.format.copyLimit) } // as many as the deck could use
        } catch {
            guard !Task.isCancelled else { return }
            shop = []
            shopMessage = "Couldn't look for cards to buy. \(error.localizedDescription)"
        }
        isShopping = false
    }
}

/// The most to pay for each card.
struct PricePicker: View {
    @Binding var maxPrice: Int
    @AppStorage("currency") private var currency = Currency.usd

    var body: some View {
        Picker("Highest price", selection: $maxPrice) {
            ForEach([1, 2, 5, 10, 20, 0], id: \.self) { price in
                Text(price == 0 ? "Any" : price.formatted(.currency(code: currency.rawValue).precision(.fractionLength(0)))).tag(price)
            }
        }
    }
}

/// One of the two cards of a swap.
struct SwapSide {
    var title: String
    var card: DeckCard
    var copies: Int
    var reasons: [String]
    var isOwned: Bool

    static func out(_ swap: Swap) -> SwapSide {
        SwapSide(title: "Take out", card: swap.out, copies: swap.copies, reasons: [swap.outReason], isOwned: true)
    }
    static func new(_ swap: Swap) -> SwapSide {
        SwapSide(title: "Put in", card: swap.card, copies: swap.copies, reasons: swap.reasons, isOwned: swap.isOwned)
    }
}

/// A card of a swap, with the reason. Tapping it shows it bigger.
struct SwapRow: View {
    let side: SwapSide
    let onTap: () -> Void

    @Environment(CollectionStore.self) private var store
    @AppStorage("currency") private var currency = Currency.usd

    var body: some View {
        let card = side.card
        Button(action: onTap) {
            HStack(spacing: 12) {
                CardThumbnail(url: card.smallImage)
                VStack(alignment: .leading, spacing: 3) {
                    Text(side.copies > 1 ? "\(side.title) ×\(side.copies)" : side.title).font(.caption.bold()).foregroundStyle(.secondary)
                    Text(card.name).font(.headline)
                    HStack(spacing: 6) {
                        ColorDots(colors: card.shownColors)
                        Text("Cost \(Int(card.manaValue))")
                        if !side.isOwned { PriceText(price: card.price(in: currency), currency: currency) }
                    }
                    .font(.caption).foregroundStyle(.secondary)
                    if !side.isOwned {
                        Label("Need to buy", systemImage: "cart").font(.caption).labelStyle(CompactLabelStyle()).foregroundStyle(.orange)
                    } else if let binder = store.library.whereabouts(of: card.name) {
                        BinderLabel(text: binder)
                    }
                    ForEach(side.reasons, id: \.self) { Text($0).font(.caption) }
                }
                Spacer(minLength: 0)
                Image(systemName: "plus.magnifyingglass").foregroundStyle(.tint).accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Shows the card bigger")
    }
}

/// The two cards of a swap, to read and compare.
struct SwapComparison: Identifiable {
    let id = UUID()
    var sides: [SwapSide]
    /// The one to show first.
    var start: Int

    init(swap: Swap, showsNew: Bool) {
        sides = [.out(swap), .new(swap)]
        start = showsNew ? 1 : 0
    }
}

/// Shows a card of a swap big enough to read. Swiping goes back and forth between the two.
struct SwapComparisonView: View {
    let comparison: SwapComparison

    @Environment(\.dismiss) private var dismiss
    @State private var current: Int

    init(comparison: SwapComparison) {
        self.comparison = comparison
        _current = State(initialValue: comparison.start)
    }

    var body: some View {
        let sides = comparison.sides
        NavigationStack {
            CardPages(ids: sides.indices.map { AnyHashable($0) },
                      current: Binding(get: { AnyHashable(current) }, set: { current = $0?.base as? Int ?? current })) { index in
                guard let index = index.base as? Int else { return AnyView(EmptyView()) }
                return AnyView(page(sides[index], hint: index == 0 ? "Swipe left for the card to put in" : "Swipe right for the card to take out"))
            }
            .ignoresSafeArea(edges: .bottom)
            .background(Color(.systemGroupedBackground))
            .navigationTitle(sides[current].title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Close") { dismiss() } } }
        }
    }

    private func page(_ side: SwapSide, hint: String) -> some View {
        ScrollView {
            VStack(spacing: 12) {
                AsyncImage(url: side.card.normalImage) { $0.resizable().scaledToFit() } placeholder: {
                    RoundedRectangle(cornerRadius: 12).fill(.quaternary).aspectRatio(63 / 88, contentMode: .fit)
                        .overlay { Text(side.card.name).font(.headline) }
                }
                .frame(maxWidth: 340)
                .accessibilityLabel("Picture of \(side.card.name)")
                Text(hint).font(.footnote).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 6) {
                    Text(side.card.name).font(.headline)
                    Text(side.card.typeLine).font(.subheadline).foregroundStyle(.secondary)
                    if let text = side.card.facts?.text, !text.isEmpty { Text(text) }
                }
                .frame(maxWidth: 340, alignment: .leading)
            }
            .frame(maxWidth: .infinity)
            .padding()
        }
        .background(Color(.systemGroupedBackground))
    }
}

/// Asks which card to take out when one is added to a full deck.
struct MakeRoomView: View {
    let deckID: UUID
    let new: Suggestion
    let isOwned: Bool
    /// Called with the deck as it was.
    let onAdded: (Deck) -> Void

    @Environment(CollectionStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    /// Nil until worked out.
    @State private var options: [Swap]?
    @State private var comparison: SwapComparison?

    var body: some View {
        NavigationStack {
            if let deck = store.library.deck(deckID) {
                List {
                    Section {
                        SwapRow(side: SwapSide(title: "Put in", card: new.card, copies: 1, reasons: new.reasons, isOwned: isOwned)) {
                            if let first = options?.first { comparison = SwapComparison(swap: first, showsNew: true) }
                        }
                    } footer: {
                        Text("Your deck is full. Choose a card to take out for this one. Tap a card to read it.")
                    }
                    if deck.hasLandToSpare {
                        Section {
                            Button("Take out a basic land") { change(deck) { $0.addReplacingBasicLand(new.card) } }
                        } footer: {
                            Text("You have \(deck.landCount) lands, and about \(deck.recommendedLands) suits this deck.")
                        }
                    }
                    if let options {
                        ForEach(options) { swap in
                            Section {
                                SwapRow(side: .out(swap)) { comparison = SwapComparison(swap: swap, showsNew: false) }
                                Button("Swap") { change(deck) { $0.apply(swap) } }
                                    .buttonStyle(.borderedProminent)
                                    .accessibilityLabel("Swap \(swap.out.name) for \(swap.card.name)")
                            }
                        }
                    } else {
                        ProgressView().frame(maxWidth: .infinity)
                    }
                    Section {
                        Button("Add it without taking a card out") { change(deck) { $0.add(new.card) } }
                    } footer: {
                        Text("The deck may lose a basic land, or go over \(deck.format.size) cards.")
                    }
                }
                .navigationTitle("Make room")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
                .sheet(item: $comparison) { SwapComparisonView(comparison: $0) }
            }
        }
        .task {
            guard options == nil, let deck = store.library.deck(deckID) else { return }
            let (card, isOwned) = (new.card, isOwned)
            options = await Task.detached { DeckHelper(deck).replacements(for: card, isOwned: isOwned) }.value
        }
    }

    private func change(_ deck: Deck, _ edit: @escaping (inout Deck) -> Void) {
        store.edit { $0.updateDeck(deckID, edit) }
        onAdded(deck)
        dismiss()
    }
}
