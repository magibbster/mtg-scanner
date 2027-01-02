import MTGCore
import SwiftUI

/// One deck list: its cards, whether the user has them, and the basic lands it needs.
struct DeckView: View {
    let id: UUID

    private enum Sheet: Identifiable {
        case add(DeckSection?), commander, suggest, swaps, balance, settings, move(Set<String>), card(String), share(URL)
        var id: String {
            switch self {
            case .add(let section): "add \(section?.rawValue ?? "")"
            case .commander: "commander"
            case .suggest: "suggest"
            case .swaps: "swaps"
            case .balance: "balance"
            case .settings: "settings"
            case .move: "move"
            case .card(let name): "card \(name)"
            case .share(let url): "share \(url)"
            }
        }
    }

    @Environment(CollectionStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @AppStorage("currency") private var currency = Currency.usd
    @State private var sheet: Sheet?
    @State private var confirmingDelete = false
    @State private var confirmingClear = false
    @State private var confirmingRemove = false
    @State private var isSelecting = false
    /// Names of the chosen cards.
    @State private var selection: Set<String> = []
    /// Only cards of this color and from this place are listed. Nil for all.
    @State private var color: ColorPile?
    @State private var place: CardPlace?

    var body: some View {
        if let deck = store.library.deck(id) {
            let selected = selection.intersection(deck.cards.map(\.name))
            let available = store.library.availability(for: deck)
            List {
                if isSelecting {
                    if let commander = deck.commander { Section("Commander") { choice(commander, available[commander.name]) } }
                } else {
                    summary(deck, available)
                    if showsCommander(deck) { commander(deck, available) }
                    if deck.format == .prerelease || !store.locations.isEmpty { pool(deck) }
                    Section("Deck help") {
                        Button("Suggest cards", systemImage: "wand.and.stars") { sheet = .suggest }
                        if !deck.cards.isEmpty { Button("Suggest swaps", systemImage: "arrow.left.arrow.right") { sheet = .swaps } }
                        Button("Check the balance", systemImage: "scalemass") { sheet = .balance }
                    }
                }
                if !isSelecting, deck.cards.contains(where: { $0.name != deck.commander?.name }) { grouping(deck) }
                if isSelecting || deck.grouping == .type { typeSections(deck, available) } else { pileSections(deck, available) }
                if !isSelecting {
                    addSection(deck)
                    BasicLandsSection(deck: deck)
                }
            }
            .navigationTitle(deck.name)
            .navigationBarBackButtonHidden(isSelecting)
            .toolbar {
                if isSelecting { selectionToolbar(deck, selected) } else { toolbar(deck) }
            }
            .sheet(item: $sheet) { sheet in
                switch sheet {
                case .add(let section): AddToDeckView(deckID: id, section: section)
                case .commander: CommanderPicker(deckID: id)
                case .suggest: SuggestionsView(deckID: id)
                case .swaps: SwapsView(deckID: id)
                case .balance: DeckBalanceView(deckID: id)
                case .settings: DeckSettingsView(deck: deck)
                case .move(let names): MoveView(ids: [], mover: { $0.move(names, of: deck, to: $1) }) { _ in stopSelecting() }
                case .card(let name): DeckCardPager(deckID: id, name: name, order: shownNames(deck))
                case .share(let url): ShareSheet(url: url).presentationDetents([.medium, .large]).ignoresSafeArea()
                }
            }
            .confirmationDialog("Delete \(deck.name)?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                Button("Delete deck", role: .destructive) {
                    dismiss()
                    store.edit { $0.deleteDeck(id) }
                }
            } message: {
                Text("Your cards stay in your collection.")
            }
            .confirmationDialog("Take every card out of \(deck.name)?", isPresented: $confirmingClear, titleVisibility: .visible) {
                Button("Clear deck", role: .destructive) { store.edit { $0.updateDeck(id) { $0.clear() } } }
            } message: {
                Text("This can't be undone. The deck stays, but empty\(deck.commander == nil ? "" : ", without its commander"). Your cards stay in your collection.")
            }
            .confirmationDialog("Remove from this deck?", isPresented: $confirmingRemove, titleVisibility: .visible) {
                Button("Remove \(cardCountText(selected.reduce(0) { $0 + deck.quantity(of: $1) }))", role: .destructive) {
                    store.edit { $0.updateDeck(id) { deck in selected.forEach { deck.setQuantity(0, of: $0) } } }
                    stopSelecting()
                }
            } message: {
                Text("Your cards stay in your collection.")
            }
        } else {
            ContentUnavailableView("This deck was deleted", systemImage: "rectangle.stack")
        }
    }

    private func summary(_ deck: Deck, _ available: [String: Availability]) -> some View {
        let missing = deck.cards.reduce(0) { $0 + (available[$1.name]?.missing ?? 0) }
        let cost = deck.cards.reduce(Decimal(0)) { $0 + ($1.price(in: currency) ?? 0) * Decimal(available[$1.name]?.missing ?? 0) }
        return Section {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(deck.cardCount) of \(deck.format.size) cards").font(.title2.bold())
                Text("\(deck.format.rawValue), \(deck.landCount) lands").foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            DeckColorPicker(deck: deck)
            if deck.missingCards > 0 {
                Label(deck.format == .prerelease ? "\(cardCountText(deck.missingCards)) short. The event needs at least 40."
                        : "\(deck.missingCards) fewer than the usual \(deck.format.size). That's fine if your group allows it.",
                      systemImage: "exclamationmark.circle.fill")
                    .foregroundStyle(.orange)
            }
            if missing > 0 {
                Label("Need \(cardCountText(missing)), about \(cost.formatted(.currency(code: currency.rawValue)))", systemImage: "cart")
            } else if !deck.cards.isEmpty {
                Label("You have every card but the basic lands", systemImage: "checkmark.circle").foregroundStyle(.green)
            }
            ForEach(deck.problems, id: \.self) { problem in
                Label(problem.text, systemImage: problem.isBroken ? "exclamationmark.triangle.fill" : "info.circle")
                    .foregroundStyle(problem.isBroken ? .red : .secondary)
            }
        }
    }

    private func commander(_ deck: Deck, _ available: [String: Availability]) -> some View {
        Section("Commander") {
            if let commander = deck.commander { row(commander, available[commander.name]) }
            Button(deck.commander == nil ? "Choose a commander" : "Change commander") { sheet = .commander }
        }
    }

    /// Which cards to build from.
    private func pool(_ deck: Deck) -> some View {
        let pools = store.library.pools(for: deck).sortedByName
        return Section {
            NavigationLink { DeckBindersView(deckID: id) } label: {
                LabeledContent("Use cards from", value: pools.isEmpty ? "All my cards" : pools.map(\.name).formatted())
            }
            LabeledContent("Cards to choose from", value: "\(store.library.cards(for: deck).cardCount)")
            if deck.format == .prerelease, let pool = pools.first {
                Button("Scan the cards you opened", systemImage: "camera.viewfinder") {
                    store.scanDestination = pool.id
                    store.tab = .scan
                }
            }
        } header: {
            Text("Your cards")
        } footer: {
            Text(pools.isEmpty ? "Choose one or more binders to build only from the cards in them."
                : deck.format == .prerelease ? "Only these cards can go in the deck. Scan everything you opened, then tap Suggest cards."
                : "Only these cards are offered and suggested.")
        }
    }

    // MARK: Grouping

    private func piles(_ deck: Deck) -> [DeckPile] {
        store.library.piles(of: deck, by: deck.grouping, color: color, place: place)
    }

    private func typeGroups(_ deck: Deck) -> [DeckGroup] {
        guard color != nil || place != nil else { return deck.sections }
        let names = Set(store.library.piles(of: deck, by: .color, color: color, place: place).flatMap(\.rows).map(\.card.name))
        return DeckGroup.groups(of: deck.sections.flatMap(\.cards).filter { names.contains($0.name) })
    }

    private func typeSections(_ deck: Deck, _ available: [String: Availability]) -> some View {
        ForEach(isSelecting ? deck.sections : typeGroups(deck)) { group in
            // Every card can be selected, so all groups are open then.
            let isClosed = deck.isClosed(group.section.rawValue) && !isSelecting
            let title = "\(group.section.rawValue) (\(group.count))"
            Section {
                if isSelecting {
                    ForEach(group.cards) { choice($0, available[$0.name]) }
                } else if !isClosed {
                    ForEach(group.cards) { row($0, available[$0.name]) }
                    addButton(group.section)
                }
            } header: {
                if isSelecting { Text(title) } else { header(title, id: group.section.rawValue, isClosed: isClosed) }
            }
        }
    }

    private func pileSections(_ deck: Deck, _ available: [String: Availability]) -> some View {
        ForEach(piles(deck)) { pile in
            let isClosed = deck.isClosed(pile.id)
            Section {
                if !isClosed { ForEach(pile.rows) { checkRow($0, deck, available[$0.card.name]) } }
            } header: {
                header("\(pile.title) (\(pile.count))", id: pile.id, isClosed: isClosed, checks: Checks(pile, in: deck))
            }
        }
    }

    /// How many copies are checked off.
    private struct Checks {
        var done: Int
        var all: Int

        init(_ pile: DeckPile, in deck: Deck) {
            done = pile.checkedCount(in: deck)
            all = pile.ownedCount
        }
    }

    /// The commander isn't on the lists for getting cards out, or part of what's picked by color or binder.
    private func showsCommander(_ deck: Deck) -> Bool {
        deck.format == .commander && (deck.commander == nil || deck.grouping == .type && color == nil && place == nil)
    }

    /// In the order they're listed, for swiping between them.
    private func shownNames(_ deck: Deck) -> [String] {
        var names = showsCommander(deck) ? [deck.commander?.name].compactMap { $0 } : []
        for name in deck.grouping == .type ? typeGroups(deck).flatMap({ $0.cards.map(\.name) }) : piles(deck).flatMap({ $0.rows.map(\.card.name) })
        where !names.contains(name) { names.append(name) }
        return names
    }

    /// How to group the cards, and which to show.
    private func grouping(_ deck: Deck) -> some View {
        let pieces = store.library.pieces(of: deck)
        let places = store.library.places(in: store.library.pieces(of: deck, withAlternatives: true))
        let owned = pieces.filter { $0.place != .missing }
        let checked = owned.filter { deck.isChecked($0.checks) }.reduce(0) { $0 + $1.card.quantity }
        let total = owned.reduce(0) { $0 + $1.card.quantity }
        // Keeps the chosen ones on the menus after their last card is gone.
        let shownColors = ColorPile.allCases.filter { pile in pile == color || pieces.contains { pile.includes($0.card) } }
        let shownPlaces = places + [place].compactMap { $0 }.filter { !places.contains($0) }
        return Section {
            Picker("Group by", selection: Binding(get: { deck.grouping }, set: { value in
                store.edit { $0.updateDeck(id) { $0.grouping = value } }
            })) {
                ForEach(DeckGrouping.allCases, id: \.self) { Text($0.rawValue) }
            }
            .pickerStyle(.segmented)
            HStack {
                Picker("Color", selection: $color) {
                    Text("All colors").tag(ColorPile?.none)
                    ForEach(shownColors, id: \.self) { Text($0.rawValue).tag(ColorPile?.some($0)) }
                }
                Spacer(minLength: 0)
                Picker("Kept in", selection: $place) {
                    Text("All binders").tag(CardPlace?.none)
                    ForEach(shownPlaces, id: \.self) {
                        Text(store.library.name(of: $0)).tag(CardPlace?.some($0))
                    }
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .buttonStyle(.borderless)
            if deck.grouping != .type, !owned.isEmpty {
                HStack {
                    Text("\(checked) of \(total) checked")
                    Spacer()
                    if deck.hasChecks {
                        Button("Clear checks") { store.edit { $0.updateDeck(id) { $0.clearChecks() } } }.buttonStyle(.borderless)
                    }
                }
            }
            if (color != nil || place != nil) && typeGroups(deck).isEmpty && piles(deck).isEmpty {
                Text("No cards match.").foregroundStyle(.secondary)
            }
        } header: {
            Text("Group cards by")
        } footer: {
            if deck.grouping != .type {
                Text("Tap a circle as you get each card out. When you put the deck away, clear the checks and use the list again. \(deck.format == .commander ? "Your commander and basic lands aren't on it." : "Basic lands aren't on it.")")
            }
        }
    }

    /// A card to get out or put back, with a circle to check it off.
    private func checkRow(_ row: DeckPileRow, _ deck: Deck, _ available: Availability?) -> some View {
        let isChecked = deck.isChecked(row.ids), isByBinder = deck.grouping == .binder, isMissing = row.ids.isEmpty
        return HStack(spacing: 12) {
            if !isMissing {
                Button { store.edit { $0.updateDeck(id) { $0.setChecked(!isChecked, row.ids) } } } label: {
                    Image(systemName: isChecked ? "checkmark.circle.fill" : "circle").font(.title2)
                        .foregroundStyle(isChecked ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
                        .frame(minWidth: 32, minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("Check off \(row.card.name)")
                .accessibilityAddTraits(isChecked ? .isSelected : [])
            }
            Button { sheet = .card(row.card.name) } label: {
                DeckCardRow(card: row.card, available: isByBinder && !isMissing ? nil : available, currency: currency,
                            binder: isByBinder ? nil : store.library.whereabouts(of: row.card.name),
                            setName: isByBinder ? row.pieces[0].setName : nil,
                            elsewhere: isByBinder && !row.pieces[0].elsewhere.isEmpty
                                ? "Or get it from \(row.pieces[0].elsewhere.map(store.library.name(of:)).formatted(.list(type: .or)))" : nil,
                            isFocus: deck.focusNames?.contains(row.card.name) == true)
                    .opacity(isChecked ? 0.5 : 1)
                    .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
    }

    /// Tapping it hides or shows the cards. The counts are always there.
    private func header(_ title: String, id group: String, isClosed: Bool, checks: Checks? = nil) -> some View {
        Button {
            withAnimation { store.edit { $0.updateDeck(id) { $0.setClosed(!isClosed, [group]) } } }
        } label: {
            HStack {
                Text(title)
                Spacer()
                if let checks, checks.all > 0 {
                    if checks.done == checks.all { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                    Text("\(checks.done) of \(checks.all)").monospacedDigit()
                }
                Image(systemName: "chevron.down").rotationEffect(.degrees(isClosed ? -90 : 0)).foregroundStyle(.tint)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title + (checks.map { $0.all > 0 ? ", \($0.done) of \($0.all) checked" : "" } ?? ""))
        .accessibilityValue(isClosed ? "Collapsed" : "Expanded")
    }

    private func addButton(_ section: DeckSection) -> some View {
        Button("Add \(section.rawValue.lowercased())", systemImage: "plus") { sheet = .add(section) }
    }

    /// Links for the types that the deck has no cards of yet.
    private func addSection(_ deck: Deck) -> some View {
        let present = Set(deck.sections.map(\.section))
        return Section("Add cards") {
            Button("Add any cards", systemImage: "plus") { sheet = .add(nil) }
            ForEach(DeckSection.allCases.filter { (deck.cards.isEmpty || deck.grouping == .type) && !present.contains($0) && $0 != .other }, id: \.self) { addButton($0) }
        }
    }

    private func row(_ card: DeckCard, _ available: Availability?) -> some View {
        Button { sheet = .card(card.name) } label: {
            DeckCardRow(card: card, available: available, currency: currency, binder: store.library.whereabouts(of: card.name),
                        isFocus: store.library.deck(id)?.focusNames?.contains(card.name) == true)
        }
        .foregroundStyle(.primary)
        .contextMenu {
            Button("Select", systemImage: "checkmark.circle") {
                selection = [card.name]
                withAnimation { isSelecting = true }
            }
        }
        .swipeActions {
            Button("Remove") { store.edit { $0.updateDeck(id) { $0.setQuantity(0, of: card.name) } } }.tint(.red)
        }
    }

    /// A card while selecting. Tapping it selects it instead of opening it.
    private func choice(_ card: DeckCard, _ available: Availability?) -> some View {
        let isSelected = selection.contains(card.name)
        return Button { selection.formSymmetricDifference([card.name]) } label: {
            HStack(spacing: 12) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle").font(.title3)
                    .foregroundStyle(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    .accessibilityHidden(true)
                DeckCardRow(card: card, available: available, currency: currency, binder: store.library.whereabouts(of: card.name),
                            isFocus: store.library.deck(id)?.focusNames?.contains(card.name) == true)
            }
        }
        .foregroundStyle(.primary)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func stopSelecting() {
        selection = []
        withAnimation { isSelecting = false }
    }

    @ToolbarContentBuilder private func selectionToolbar(_ deck: Deck, _ selected: Set<String>) -> some ToolbarContent {
        let all = Set(deck.cards.map(\.name))
        ToolbarItem(placement: .topBarTrailing) {
            Button("Done") { stopSelecting() }
        }
        ToolbarItem(placement: .topBarLeading) {
            Button(selected == all ? "Select none" : "Select all") { selection = selected == all ? [] : all }
        }
        ToolbarItemGroup(placement: .bottomBar) {
            Button("Move…") { sheet = .move(selected) }.disabled(selected.isEmpty)
            Button("Keep") {
                store.edit { $0.updateDeck(id) { $0.keptNames = ($0.keptNames ?? []).union(selected) } }
                stopSelecting()
            }
            .accessibilityHint("Suggest swaps won't take these cards out")
            .disabled(selected.isEmpty)
            Spacer()
            Text("\(selected.count) selected").font(.subheadline)
            Spacer()
            Button("Remove", role: .destructive) { confirmingRemove = true }.disabled(selected.isEmpty)
        }
    }

    @ToolbarContentBuilder private func toolbar(_ deck: Deck) -> some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            Menu {
                if !deck.cards.isEmpty { Button("Select cards", systemImage: "checkmark.circle") { withAnimation { isSelecting = true } } }
                let sections = deck.grouping == .type ? deck.sections.map(\.section.rawValue) : piles(deck).map(\.id)
                if sections.contains(where: { !deck.isClosed($0) }) {
                    Button("Collapse all", systemImage: "rectangle.compress.vertical") { close(true, sections) }
                }
                if sections.contains(where: deck.isClosed) {
                    Button("Expand all", systemImage: "rectangle.expand.vertical") { close(false, sections) }
                }
                Divider()
                Button("Name and format…", systemImage: "pencil") { sheet = .settings }
                Button("Export deck list…", systemImage: "square.and.arrow.up") { share(deck.listText, as: deck.name) }
                Button("Export shopping list…", systemImage: "cart") {
                    share(store.library.shoppingText(for: deck), as: "\(deck.name) shopping list")
                }
                Button("Duplicate", systemImage: "plus.square.on.square") { store.edit { _ = $0.addDeck(deck) } }
                Divider()
                if !deck.cards.isEmpty { Button("Clear deck…", systemImage: "xmark.bin", role: .destructive) { confirmingClear = true } }
                Button("Delete…", systemImage: "trash", role: .destructive) { confirmingDelete = true }
            } label: {
                Label("More", systemImage: "ellipsis.circle")
            }
        }
    }

    private func close(_ isClosed: Bool, _ sections: [String]) {
        withAnimation { store.edit { $0.updateDeck(id) { $0.setClosed(isClosed, sections) } } }
    }

    private func share(_ text: String, as title: String) {
        do {
            sheet = .share(try ExportedFile.write(text, title: title, format: .decklist))
        } catch {
            store.errorMessage = "The file couldn't be created. \(error.localizedDescription)"
        }
    }
}

struct DeckCardRow: View {
    let card: DeckCard
    let available: Availability?
    let currency: Currency
    /// Where the user's copies are.
    var binder: String?
    /// The set to look for.
    var setName: String?
    /// Other places to get it from.
    var elsewhere: String?
    /// Whether the deck is built around it.
    var isFocus = false

    var body: some View {
        HStack(spacing: 12) {
            CardThumbnail(url: card.smallImage)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(card.name).font(.headline)
                    if isFocus { Image(systemName: "star.fill").font(.caption).foregroundStyle(.yellow).accessibilityLabel("Built around this card") }
                }
                HStack(spacing: 6) {
                    ColorDots(colors: card.shownColors)
                    Text(card.typeLine).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                if let available { AvailabilityLabel(available: available).font(.caption).labelStyle(CompactLabelStyle()) }
                if let setName, !setName.isEmpty { Text(setName).font(.caption).foregroundStyle(.secondary) }
                if let elsewhere { Text(elsewhere).font(.caption).foregroundStyle(.tint) }
                if let binder { BinderLabel(text: binder) }
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 2) {
                if card.quantity > 1 { Text("×\(card.quantity)").font(.headline) }
                if let missing = available?.missing, missing > 0 {
                    PriceText(price: card.price(in: currency), currency: currency).font(.subheadline)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct AvailabilityLabel: View {
    let available: Availability

    var body: some View {
        if available.missing > 0 {
            Label(available.owned > 0 ? "Need \(available.missing) more" : "Need it", systemImage: "cart").foregroundStyle(.orange)
        } else {
            Label("Have it", systemImage: "checkmark").foregroundStyle(.green)
        }
    }
}

private struct BasicLandsSection: View {
    let deck: Deck
    @Environment(CollectionStore.self) private var store

    var body: some View {
        Section {
            Toggle("Work out lands for me", isOn: Binding(get: { deck.chosenBasics == nil }, set: { isAutomatic in
                // Start from what was worked out.
                let current = Dictionary(uniqueKeysWithValues: deck.basics.map { ($0.land.rawValue, $0.count) })
                edit { $0.chosenBasics = isAutomatic ? nil : current }
            }))
            if let chosen = deck.chosenBasics {
                ForEach(BasicLand.allCases, id: \.self) { land in
                    let count = chosen[land.rawValue] ?? 0
                    Stepper("\(count) \(land.rawValue)", value: Binding(get: { count }, set: { value in
                        edit { $0.chosenBasics?[land.rawValue] = value }
                    }), in: 0...99)
                }
            } else if deck.basics.isEmpty {
                Text("Add some cards to see which lands you need.").foregroundStyle(.secondary)
            } else {
                ForEach(deck.basics) { basic in
                    LabeledContent(basic.land.rawValue, value: "\(basic.count)")
                }
            }
        } header: {
            Text("Basic lands (\(deck.basics.reduce(0) { $0 + $1.count }))")
        } footer: {
            Text("You don't need to scan basic lands. These are the ones to have ready, and they're included when you export the deck.")
        }
    }

    private func edit(_ change: (inout Deck) -> Void) { store.edit { $0.updateDeck(deck.id, change) } }
}

/// The cards of a deck. Swiping sideways goes through them in the order they're listed.
private struct DeckCardPager: View {
    let deckID: UUID
    /// The names of the cards.
    let order: [String]

    @Environment(CollectionStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var current: String?

    init(deckID: UUID, name: String, order: [String]) {
        self.deckID = deckID
        self.order = order
        _current = State(initialValue: name)
    }

    var body: some View {
        let names = order.filter { (store.library.deck(deckID)?.quantity(of: $0) ?? 0) > 0 }
        NavigationStack {
            CardPages(ids: names, current: Binding(get: { current.map { AnyHashable($0) } }, set: { current = $0?.base as? String })) { name in
                guard let name = name.base as? String else { return AnyView(EmptyView()) }
                return AnyView(DeckCardView(deckID: deckID, name: name, close: { dismiss() }).environment(store))
            }
            .ignoresSafeArea()
            .background(Color(.systemGroupedBackground))
            .navigationTitle(current ?? "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if names.count > 1, let current, let index = names.firstIndex(of: current) {
                    ToolbarItem(placement: .topBarLeading) {
                        Text("\(index + 1) of \(names.count)").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}

/// One card of a deck, with its number of copies.
private struct DeckCardView: View {
    let deckID: UUID
    let name: String
    /// Closes the pages, because the card is gone.
    let close: () -> Void

    @Environment(CollectionStore.self) private var store
    @AppStorage("currency") private var currency = Currency.usd

    var body: some View {
        Form {
            if let deck = store.library.deck(deckID), let card = deck.cards.first(where: { $0.name == name }) {
                Section {
                    AsyncImage(url: card.normalImage) { $0.resizable().scaledToFit() } placeholder: {
                        RoundedRectangle(cornerRadius: 12).fill(.quaternary).aspectRatio(63 / 88, contentMode: .fit)
                    }
                    .frame(maxWidth: 260)
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                    .accessibilityLabel("Picture of \(card.name)")
                }
                Section {
                    let available = store.library.availability(for: deck)[name]
                    let usable = store.library.cards(for: deck).filter { $0.name == name }.cardCount
                    Stepper("In this deck: \(card.quantity)",
                            onIncrement: deck.canAdd(card, owned: usable) ? { edit { $0.setQuantity(card.quantity + 1, of: name) } } : nil,
                            onDecrement: card.quantity > 1 ? { edit { $0.setQuantity(card.quantity - 1, of: name) } } : nil)
                    if let available {
                        LabeledContent("You own", value: "\(available.owned)")
                        AvailabilityLabel(available: available)
                    }
                    if let binder = store.library.whereabouts(of: name) { LabeledContent("Kept in", value: binder) }
                    LabeledContent("Price") { PriceText(price: card.price(in: currency), currency: currency) }
                    if let url = card.scryfallURI { Link("View on Scryfall", destination: url) }
                }
                if deck.commander?.name != name && !card.isLand {
                    let interests = DeckHelper.interests(of: card, known: store.entries.map { DeckCard($0) })
                    Section {
                        Toggle("Build around this card", isOn: Binding(get: { deck.isFocus(name) }, set: { isOn in
                            edit { deck in
                                var names = deck.focusNames ?? []
                                if isOn { names.insert(name) } else { names.remove(name) }
                                deck.focusNames = names
                            }
                        }))
                    } footer: {
                        Text(interests.isEmpty ? "Nothing on this card asks for a certain kind of card, so this changes little."
                            : "Suggestions will favor cards that work with it: \(interests.formatted()).")
                    }
                }
                Section {
                    if deck.format == .commander, deck.commanderName != name, card.facts?.canBeCommander == true {
                        Button("Make this the commander") { edit { $0.lead(with: card) } }
                    }
                    Button("Remove from deck", role: .destructive) {
                        close()
                        edit { $0.setQuantity(0, of: name) }
                    }
                }
            }
        }
    }

    private func edit(_ change: (inout Deck) -> Void) { store.edit { $0.updateDeck(deckID, change) } }
}

/// Makes a deck, or changes the name and format of one.
struct DeckSettingsView: View {
    var deck: Deck?
    /// A binder whose cards go into the new deck.
    var binder: Location?
    var onCreated: (UUID) -> Void = { _ in }

    @Environment(CollectionStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var format = DeckFormat.commander

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Deck name", text: $name)
                } footer: {
                    if let binder {
                        Text("Every card in \(binder.name) goes on the deck list (\(cardCountText(store.library.entries(in: binder.id).cardCount))). The cards stay in the binder.")
                    }
                }
                Section("Format") {
                    ForEach(DeckFormat.allCases, id: \.self) { choice in
                        Button { format = choice } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(choice.rawValue)
                                    Text(choice.explanation).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "checkmark").foregroundStyle(.tint).opacity(format == choice ? 1 : 0)
                            }
                        }
                        .foregroundStyle(.primary)
                        .accessibilityLabel(choice.rawValue)
                        .accessibilityHint(choice.explanation)
                        .accessibilityAddTraits(format == choice ? .isSelected : [])
                    }
                }
            }
            .navigationTitle(deck == nil ? "New deck" : "Name and format")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(deck == nil ? "Create" : "Save") { save() } }
            }
            .onAppear {
                if let deck {
                    name = deck.name
                    format = deck.format
                } else if let binder {
                    name = binder.name
                    format = store.library.likelyFormat(of: binder)
                }
            }
        }
    }

    private func save() {
        dismiss()
        if let deck {
            store.edit {
                $0.updateDeck(deck.id) { $0.name = name; $0.format = format }
                $0.addPool(for: deck.id)
            }
        } else {
            if let binder {
                return onCreated(store.edit {
                    var deck = $0.deck(from: binder, format: format)
                    deck.name = name
                    return $0.addDeck(deck)
                })
            }
            let isUnnamed = name.trimmingCharacters(in: .whitespaces).isEmpty
            onCreated(store.edit {
                let id = $0.addDeck(Deck(name: isUnnamed && format == .prerelease ? "Prerelease" : name, format: format))
                $0.addPool(for: id)
                return id
            })
        }
    }
}

/// Chooses the binders a deck is built from.
private struct DeckBindersView: View {
    let deckID: UUID
    @Environment(CollectionStore.self) private var store

    var body: some View {
        List {
            if let deck = store.library.deck(deckID) {
                let chosen = Set(store.library.pools(for: deck).map(\.id))
                Section {
                    row("All my cards", count: store.entries.cardCount, isOn: chosen.isEmpty) { [] }
                }
                Section {
                    ForEach(store.locations.sortedByName) { binder in
                        row(binder.name, count: store.library.entries(in: binder.id).cardCount, isOn: chosen.contains(binder.id)) {
                            chosen.symmetricDifference([binder.id])
                        }
                    }
                } header: {
                    Text("Binders")
                } footer: {
                    Text("Choose as many as you like. Cards already in the deck stay there.")
                }
            }
        }
        .navigationTitle("Use cards from")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ name: String, count: Int, isOn: Bool, choose: @escaping () -> Set<UUID>) -> some View {
        Button {
            store.edit { $0.updateDeck(deckID) { $0.poolIDs = choose() } }
        } label: {
            HStack {
                Text(name)
                Spacer()
                Text(cardCountText(count)).foregroundStyle(.secondary)
                Image(systemName: "checkmark").foregroundStyle(.tint).opacity(isOn ? 1 : 0).accessibilityHidden(true)
            }
        }
        .foregroundStyle(.primary)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
