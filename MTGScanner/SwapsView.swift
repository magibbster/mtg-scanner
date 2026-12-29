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
                        kept(deck)
                    }
                }
                .navigationTitle("Suggested swaps")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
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
                    row("Take out", swap.out, swap.copies, [swap.outReason])
                    row("Put in", swap.card, swap.copies, swap.reasons, isOwned: swap.isOwned)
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
                    Text(includesShop ? "No clear improvements found. Your deck looks good."
                        : "None of your other cards would clearly improve this deck.").foregroundStyle(.secondary)
                }
            }
        } else {
            ProgressView().frame(maxWidth: .infinity)
        }
    }

    private func row(_ title: String, _ card: DeckCard, _ copies: Int, _ reasons: [String], isOwned: Bool = true) -> some View {
        HStack(spacing: 12) {
            CardThumbnail(url: card.smallImage)
            VStack(alignment: .leading, spacing: 3) {
                Text(copies > 1 ? "\(title) ×\(copies)" : title).font(.caption.bold()).foregroundStyle(.secondary)
                Text(card.name).font(.headline)
                HStack(spacing: 6) {
                    ColorDots(colors: card.shownColors)
                    Text("Cost \(Int(card.manaValue))")
                    if !isOwned { PriceText(price: card.price(in: currency), currency: currency) }
                }
                .font(.caption).foregroundStyle(.secondary)
                if !isOwned {
                    Label("Need to buy", systemImage: "cart").font(.caption).labelStyle(CompactLabelStyle()).foregroundStyle(.orange)
                } else if let binder = store.library.whereabouts(of: card.name) {
                    BinderLabel(text: binder)
                }
                ForEach(reasons, id: \.self) { Text($0).font(.caption) }
            }
        }
        .accessibilityElement(children: .combine)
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
        let result = await Task.detached { DeckHelper(deck).swaps(from: mine, toBuy: shop) }.value
        guard !Task.isCancelled else { return }
        swaps = result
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
