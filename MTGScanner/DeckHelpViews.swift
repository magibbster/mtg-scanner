import MTGCore
import SwiftUI

/// Cards that would improve a deck, each with the reason.
struct SuggestionsView: View {
    let deckID: UUID
    /// What to find cards for. Nil for whatever the deck needs most.
    @State var need: CardNeed?

    private enum Source: String, CaseIterable { case mine = "My cards", shop = "Cards to buy" }

    /// Everything the lists depend on.
    private struct Request: Equatable {
        var deck: Deck
        var need: CardNeed?
        var cards: Int
    }
    private struct ShopRequest: Equatable {
        var isOn: Bool
        var need: CardNeed?
        var maxPrice: Int
        var colors: Set<String>
        var commander: String?
    }

    @Environment(CollectionStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @AppStorage("currency") private var currency = Currency.usd
    @AppStorage("suggestionPrice") private var maxPrice = 2
    @State private var source = Source.mine
    @State private var section: DeckSection?
    @State private var mine: [DeckCard] = []
    @State private var suggestions: [Suggestion] = []
    @State private var shop: [DeckCard] = []
    @State private var shopSuggestions: [Suggestion] = []
    @State private var isShopping = false
    @State private var shopMessage: String?
    @State private var beforeFilling: Deck?
    @State private var added = 0
    /// The card to make room for, because the deck is full.
    @State private var incoming: Suggestion?
    @State private var reading: CardReading?
    /// The deck before and after the last swap.
    @State private var lastSwap: (before: Deck, after: Deck)?

    init(deckID: UUID, need: CardNeed? = nil, startsWithCardsToBuy: Bool = false) {
        self.deckID = deckID
        _need = State(initialValue: need)
        _source = State(initialValue: startsWithCardsToBuy ? .shop : .mine)
    }

    var body: some View {
        NavigationStack {
            if let deck = store.library.deck(deckID) {
                List {
                    if deck.format == .commander && deck.commander == nil {
                        Text("Choose a commander first. The suggestions are based on it.")
                    } else {
                        if let lastSwap, lastSwap.after == deck {
                            Button("Undo the last swap", systemImage: "arrow.uturn.backward") {
                                store.edit { $0.updateDeck(deckID) { $0 = lastSwap.before } }
                                self.lastSwap = nil
                            }
                        }
                        options(deck)
                        if deck.missingCards > 0 || beforeFilling != nil { fill(deck) }
                        if !deck.usesOnlyOwnedCards {
                            Section {
                                Picker("Show", selection: $source) { ForEach(Source.allCases, id: \.self) { Text($0.rawValue) } }
                                    .pickerStyle(.segmented)
                                if source == .shop { PricePicker(maxPrice: $maxPrice) }
                            } footer: {
                                if source == .shop {
                                    Text("Found on Scryfall using its community's tags, and Commander popularity from EDHREC.")
                                }
                            }
                        }
                        if source == .mine || deck.usesOnlyOwnedCards {
                            groups(suggestions, deck, empty: store.library.pools(for: deck).isEmpty ? "None of your other cards fit."
                                : "No other cards in the binders you chose fit.")
                        } else if isShopping {
                            ProgressView().frame(maxWidth: .infinity)
                        } else {
                            groups(shopSuggestions, deck, empty: shopMessage ?? "Nothing found at this price.")
                        }
                    }
                }
                .navigationTitle("Suggested cards")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
                .sheet(item: $reading) { CardReadingView(reading: $0) }
                .sheet(item: $incoming) { new in
                    MakeRoomView(deckID: deckID, new: new, isOwned: store.entries.contains { $0.name == new.card.name }) { before in
                        if let after = store.library.deck(deckID) { lastSwap = (before, after) }
                    }
                }
                .task(id: Request(deck: deck, need: need, cards: mine.count + shop.count)) { await suggest(deck) }
                .task(id: ShopRequest(isOn: !deck.usesOnlyOwnedCards, need: need, maxPrice: maxPrice, colors: deck.colors,
                                      commander: deck.commanderName)) { await goShopping(deck) }
            }
        }
        .onAppear { mine = store.library.deck(deckID).map(store.library.cards)?.deckCards ?? [] }
    }

    private func owned(_ card: DeckCard) -> Int { mine.first { $0.name == card.name }?.quantity ?? 0 }

    @ViewBuilder private func options(_ deck: Deck) -> some View {
        Section {
            DeckColorPicker(deck: deck)
            if deck.format != .commander, deck.colors.isEmpty {
                let best = DeckHelper.colorOptions(for: deck.format, in: mine).prefix(3)
                ForEach(best) { option in
                    Button {
                        store.edit { $0.updateDeck(deckID) { $0.chosenColors = Set(option.colors.map(\.rawValue)) } }
                    } label: {
                        HStack {
                            Text("Use")
                            ColorDots(colors: option.colors, size: 16)
                            Spacer()
                            Text("\(cardCountText(option.cards)), \(option.creatures) creatures, \(option.removal) removal")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Picker("Looking for", selection: $need) {
                Text("What the deck needs").tag(CardNeed?.none)
                Section("Jobs") {
                    ForEach(CardRole.allCases, id: \.self) { Text($0.rawValue).tag(CardNeed?.some(.role($0))) }
                }
                Section("Help against") {
                    ForEach(Threat.allCases, id: \.self) { Text($0.rawValue).tag(CardNeed?.some(.against($0))) }
                }
            }
            Picker("Type", selection: $section) {
                Text("All types").tag(DeckSection?.none)
                ForEach(DeckSection.allCases.filter { $0 != .lands }, id: \.self) { Text($0.rawValue).tag(DeckSection?.some($0)) }
            }
            OwnedOnlyToggle(deck: deck)
        } footer: {
            if deck.format != .commander && deck.colors.isEmpty { Text("Your best color pairs are listed first. Tap one to use it.") }
        }
    }

    /// The best cards of each type, or more if only one type is shown.
    @ViewBuilder private func groups(_ suggestions: [Suggestion], _ deck: Deck, empty: String) -> some View {
        let reasons = Dictionary(suggestions.map { ($0.id, $0.reasons) }, uniquingKeysWith: { first, _ in first })
        let shown = DeckGroup.groups(of: suggestions.map(\.card)).filter { section == nil || $0.section == section }
        let limit = section == nil ? 8 : 40
        ForEach(shown) { group in
            Section(group.section.rawValue) {
                ForEach(group.cards.prefix(limit)) { card in
                    AddCardRow(card: card, deck: deck, owned: owned(card), reasons: reasons[card.name] ?? [],
                               onAdd: deck.missingCards > 0 ? nil : { incoming = Suggestion(card: card, reasons: reasons[card.name] ?? []) },
                               onRead: { reading = CardReading(cards: shown.flatMap { $0.cards.prefix(limit) }, start: card.name) })
                }
                if section == nil && group.cards.count > limit {
                    Button("More \(group.section.rawValue.lowercased())") { section = group.section }
                }
            }
        }
        if shown.isEmpty {
            Section {
                if let need, source == .mine || deck.usesOnlyOwnedCards {
                    Text("You don't have a good card for this: \(need.label). " + empty).foregroundStyle(.secondary)
                    // A prerelease deck can only use the cards that were opened.
                    if deck.format != .prerelease {
                        Button("See cards to buy", systemImage: "cart") {
                            source = .shop
                            store.edit { $0.updateDeck(deckID) { $0.usesOnlyOwnedCards = false } }
                        }
                    }
                } else {
                    Text(empty).foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder private func fill(_ deck: Deck) -> some View {
        Section {
            if let beforeFilling {
                LabeledContent("Added", value: cardCountText(added))
                if deck.missingCards > 0 {
                    Text("You don't have enough cards that fit this deck to fill it.").foregroundStyle(.secondary)
                }
                Button("Undo") {
                    store.edit { $0.updateDeck(deckID) { $0 = beforeFilling } }
                    self.beforeFilling = nil
                }
            } else {
                Button("Fill the deck from my cards") {
                    let full = DeckHelper(deck).filled(from: mine)
                    added = full.cards.reduce(0) { $0 + $1.quantity } - deck.cards.reduce(0) { $0 + $1.quantity }
                    beforeFilling = deck
                    store.edit { $0.updateDeck(deckID) { $0 = full } }
                }
                .disabled(mine.isEmpty || deck.cardCount >= deck.format.size || (deck.format != .commander && deck.colors.isEmpty))
            }
        } footer: {
            Text(deck.format != .commander && deck.colors.isEmpty ? "Choose your colors first."
                : "Picks the strongest deck it can find from the cards you own, keeping the ones already in it. Then swap any you don't like.")
        }
    }

    private func suggest(_ deck: Deck) async {
        let (mine, shop, need) = (mine, shop, need)
        let names = Set(store.entries.map(\.name))
        let result = await Task.detached {
            let helper = DeckHelper(deck)
            // The search already found cards for the job.
            return (helper.suggestions(from: mine, need: need, limit: 400),
                    helper.suggestions(from: shop.filter { !names.contains($0.name) }, limit: 400))
        }.value
        guard !Task.isCancelled else { return }
        (suggestions, shopSuggestions) = result
    }

    private func goShopping(_ deck: Deck) async {
        shop = []
        shopMessage = nil
        guard !deck.usesOnlyOwnedCards, deck.format != .commander || deck.commander != nil else { return isShopping = false }
        isShopping = true
        do {
            let found = try await store.client.suggestions(for: deck, need: need, maxPrice: maxPrice == 0 ? nil : maxPrice, currency: currency)
            guard !Task.isCancelled else { return }
            shop = found.map { DeckCard($0, quantity: deck.format.copyLimit) } // as many as the deck could use
        } catch {
            guard !Task.isCancelled else { return }
            shopMessage = error.localizedDescription
        }
        isShopping = false
    }
}

/// How the deck compares with what usually works.
struct DeckBalanceView: View {
    let deckID: UUID

    private struct Choice: Identifiable {
        let need: CardNeed
        var id: CardNeed { need }
    }

    @Environment(CollectionStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var finding: Choice?

    var body: some View {
        NavigationStack {
            if let deck = store.library.deck(deckID) {
                let helper = DeckHelper(deck)
                List {
                    Section {
                        ForEach(helper.balance) { row($0) }
                    } footer: {
                        Text("These are the usual numbers for a \(deck.format.size)-card deck, not rules. One card can count in several rows.")
                    }
                    Section {
                        ForEach(helper.matchups) { row($0) }
                    } header: {
                        Text("Against other decks")
                    } footer: {
                        Text("Goes by the cards you have against each kind of deck, so it changes as you add cards. It's a guide, because every deck and player is different. The dots are colors that often play this way.")
                    }
                    Section("Cards at each cost") {
                        CurveChart(counts: helper.curve)
                        LabeledContent("Average cost", value: helper.averageCost.formatted(.number.precision(.fractionLength(1))))
                    }
                    Section("Tips") {
                        ForEach(helper.tips, id: \.self) { Text($0) }
                        Text("Most of your cards should cost 2, 3 or 4, with only a few at 6 or more.")
                        Text(deck.format == .commander
                            ? "Pick cards that help your commander do its thing. A card that does two jobs is better than one that does one."
                            : deck.format == .prerelease ? "Play two colors, about 16 creatures, and all the good removal you opened."
                            : "Decide how you want to win, then choose cards that help with that.")
                        Text("Play a few games, notice which cards you're never glad to draw, and swap those first.")
                    }
                    Section {
                        if deck.format == .commander {
                            if let name = deck.commander?.name, let url = link("https://edhrec.com/route/", ["cc": name]) {
                                Link("What others play with \(name)", destination: url)
                            }
                            Link("Find combos in your deck", destination: URL(string: "https://commanderspellbook.com/find-my-combos/")!)
                        } else if deck.format == .prerelease {
                            Link("Official prerelease guide", destination: URL(string: "https://magic.wizards.com/en/news/feature/foundations-prerelease-guide")!)
                        } else {
                            Link("Popular Standard decks", destination: URL(string: "https://www.mtggoldfish.com/metagame/standard")!)
                        }
                        ShareLink("Copy or send the deck list", item: deck.listText)
                    } header: {
                        Text("From the community")
                    } footer: {
                        Text(deck.format == .commander ? "EDHREC shows the most played cards for your commander. Commander Spellbook finds combos in a deck list you paste in."
                            : deck.format == .prerelease ? "Written for the Foundations set, but the advice applies to any prerelease."
                            : "MTGGoldfish shows the decks people are winning with now.")
                    }
                }
                .navigationTitle("Deck balance")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
                .sheet(item: $finding) { SuggestionsView(deckID: deckID, need: $0.need) }
            }
        }
    }

    private func row(_ item: BalanceItem) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(item.name).font(.headline)
                Spacer()
                Text("\(item.count)").font(.headline).monospacedDigit()
                switch item.status {
                case .good: Label("Good", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                case .low: Label("Low", systemImage: "arrow.down.circle.fill").foregroundStyle(.orange)
                case .high: Label("High", systemImage: "arrow.up.circle.fill").foregroundStyle(.orange)
                }
            }
            Text("Usually \(item.range.lowerBound) to \(item.range.upperBound). \(item.advice)").font(.caption).foregroundStyle(.secondary)
            if let role = item.role, item.status == .low {
                Button("Find cards") { finding = Choice(need: .role(role)) }
                    .buttonStyle(.borderless).font(.subheadline).accessibilityLabel("Find cards for \(item.name)")
            }
        }
        .labelStyle(CompactLabelStyle())
    }

    private func row(_ matchup: Matchup) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(matchup.threat.rawValue).font(.headline)
                ColorDots(colors: matchup.threat.colors)
                Spacer()
                switch matchup.status {
                case .strong: Label("Strong", systemImage: "checkmark.shield.fill").foregroundStyle(.green)
                case .ok: Label("OK", systemImage: "shield").foregroundStyle(.secondary)
                case .weak: Label("Weak", systemImage: "exclamationmark.shield.fill").foregroundStyle(.orange)
                }
            }
            Text(matchup.detail).font(.caption).foregroundStyle(.secondary)
            if matchup.status == .weak {
                Button("Find cards") { finding = Choice(need: .against(matchup.threat)) }
                    .buttonStyle(.borderless).font(.subheadline).accessibilityLabel("Find cards against \(matchup.threat.rawValue)")
            }
        }
        .labelStyle(CompactLabelStyle())
    }

    private func link(_ address: String, _ query: [String: String]) -> URL? {
        var parts = URLComponents(string: address)
        parts?.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        return parts?.url
    }
}

/// Lists give labels a wide icon column. This keeps the icon next to the text.
struct CompactLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon
            configuration.title
        }
    }
}

/// The mana curve: one bar for each cost.
private struct CurveChart: View {
    /// For costs 0 to 5, and 6 or more.
    let counts: [Int]

    var body: some View {
        let highest = max(counts.max() ?? 0, 1)
        HStack(alignment: .bottom, spacing: 8) {
            ForEach(Array(counts.enumerated()), id: \.offset) { cost, count in
                VStack(spacing: 4) {
                    Text("\(count)").font(.caption).monospacedDigit()
                    UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4)
                        .fill(.tint)
                        .frame(maxWidth: 28)
                        .frame(height: max(1, 90 * CGFloat(count) / CGFloat(highest)))
                    Text(cost == 6 ? "6+" : "\(cost)").font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement()
                .accessibilityLabel("Cost \(cost)\(cost == 6 ? " or more" : ""): \(cardCountText(count))")
            }
        }
        .padding(.vertical, 4)
    }
}
