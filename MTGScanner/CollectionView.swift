import MTGCore
import SwiftUI

struct CollectionView: View {
    var body: some View {
        NavigationStack {
            CardListView(locationID: nil)
                .navigationDestination(for: CardRoute.self) { CardPager(route: $0) }
        }
    }
}

/// Searchable, sortable list of the whole collection, or of one binder. Goes in a navigation stack
/// that shows `CardPager` for a `CardRoute`.
struct CardListView: View {
    /// Nil for the whole collection.
    let locationID: UUID?

    private enum Sheet: Identifiable {
        case add, filter, export, importFile, move, changeSome, about, makeDeck
        var id: Self { self }
    }

    @Environment(CollectionStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @AppStorage("currency") private var currency = Currency.usd
    @AppStorage("sort") private var savedSort = SortField.dateAdded
    @AppStorage("sortAscending") private var savedAscending = false
    @State private var query = CollectionQuery()
    @State private var sheet: Sheet?
    @State private var editMode = EditMode.inactive
    @State private var selection: Set<UUID> = []
    @State private var confirmingDelete = false
    /// The cards that the move sheet or delete question is about.
    @State private var affected: Set<UUID> = []
    @State private var namePrompt: LocationNamePrompt?

    private var location: Location? { store.library.location(locationID) }
    private var entries: [CollectionEntry] { locationID.map(store.library.entries(in:)) ?? store.entries }

    var body: some View {
        @Bindable var store = store
        let shown = query.apply(to: entries, currency: currency)
        // Cards selected before the search or filter changed may no longer be visible.
        let ids = shown.map(\.id)
        let selected = selection.intersection(ids)

        // Outside select mode, a selection would swallow the taps that should open a card.
        List(selection: editMode.isEditing ? $selection : nil) {
            if !shown.isEmpty {
                Section {
                    summary(shown)
                    if location != nil && !editMode.isEditing {
                        scanButton
                        Button("Make a deck from this binder", systemImage: "rectangle.stack.badge.plus") { sheet = .makeDeck }
                    }
                }
                if query.sort == .commander {
                    let commanders = shown.filter(\.canBeCommander), others = shown.filter { !$0.canBeCommander }
                    Section("Commanders (\(commanders.cardCount))") {
                        if commanders.isEmpty { Text("None of these cards can be a commander.").foregroundStyle(.secondary) }
                        rows(commanders, ids: ids)
                    }
                    if !others.isEmpty {
                        Section {
                            rows(others, ids: ids)
                        } header: {
                            Text("Other cards (\(others.cardCount))")
                        } footer: {
                            priceNote
                        }
                    }
                } else {
                    Section {
                        rows(shown, ids: ids)
                    } footer: {
                        priceNote
                    }
                }
            }
        }
        .environment(\.editMode, $editMode)
        .overlay { if shown.isEmpty { emptyState } }
        .navigationTitle(location?.name ?? "Collection")
        .searchable(text: $query.searchText, prompt: "Name, set, type or notes")
        // A separate task, because SwiftUI cancels the refresh action when the list redraws.
        .refreshable { await Task { await store.refreshPrices() }.value }
        .toolbar {
            if editMode.isEditing { selectionToolbar(selected, all: Set(ids)) } else { toolbar }
        }
        .toolbar(editMode.isEditing ? .hidden : .automatic, for: .tabBar)
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .add: AddCardView(location: locationID)
            case .filter: FilterView(query: $query, currency: currency, entries: entries, showsLocations: locationID == nil)
            case .export: ExportView(name: location?.name ?? "MTG collection", shown: shown, all: entries, currency: currency,
                                     isWholeCollection: locationID == nil)
            case .importFile: ImportView(destination: locationID)
            case .about: AboutView()
            case .makeDeck: DeckSettingsView(binder: location) { store.deckToOpen = $0 }
            case .changeSome:
                if let entry = affected.first.flatMap(store.entry) { ChangeCopiesView(entry: entry) }
            case .move: MoveView(ids: affected) { _ in stopSelecting() }
            }
        }
        .alert("Something went wrong", isPresented: Binding(
            get: { store.errorMessage != nil }, set: { if !$0 { store.errorMessage = nil } }
        )) {} message: { Text(store.errorMessage ?? "") }
        .locationNamePrompt($namePrompt)
        .confirmationDialog("Delete from your collection?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete \(cardCountText(shown.filter { affected.contains($0.id) }.cardCount))", role: .destructive) {
                store.delete(affected)
                stopSelecting()
            }
        }
        .onChange(of: store.locations) {
            // Forget filters on deleted binders, and leave this screen if its own binder was deleted.
            query.locations.formIntersection([nil] + store.locations.map { Optional($0.id) })
            if locationID != nil && location == nil { dismiss() }
        }
        .onAppear {
            query.sort = savedSort
            query.ascending = savedAscending
        }
        .onChange(of: query.sort) { _, sort in savedSort = sort }
        .onChange(of: query.ascending) { _, ascending in savedAscending = ascending }
    }

    private var priceNote: some View { Text("Prices from Scryfall, updated daily.") }

    /// `ids` are all the cards in the list, for swiping between them.
    private func rows(_ entries: [CollectionEntry], ids: [UUID]) -> some View {
        ForEach(entries) { entry in
            NavigationLink(value: CardRoute(id: entry.id, ids: ids)) {
                CardRow(entry: entry, currency: currency,
                        location: locationID == nil ? store.library.location(entry.locationID)?.name : nil)
            }
            .contextMenu { if !editMode.isEditing { menu(for: entry) } } preview: { CardPreview(entry: entry) }
        }
        .onDelete { offsets in store.delete(Set(offsets.map { entries[$0].id })) }
        .deleteDisabled(editMode.isEditing) // hides the red buttons beside the checkmarks
    }

    /// Opens the scanner with this binder chosen.
    private var scanButton: some View {
        Button("Scan cards into this binder", systemImage: "camera.viewfinder") {
            store.scanDestination = locationID
            store.tab = .scan
        }
    }

    private func summary(_ shown: [CollectionEntry]) -> some View {
        let unpriced = shown.unpricedCount(in: currency)
        return VStack(alignment: .leading, spacing: 4) {
            Text(shown.totalValue(in: currency), format: .currency(code: currency.rawValue))
                .font(.title.bold())
            Text("\(cardCountText(shown.cardCount)), \(shown.uniqueCount.formatted()) unique" + (unpriced > 0 ? ", \(unpriced) without a price" : ""))
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func menu(for entry: CollectionEntry) -> some View {
        Button("Select", systemImage: "checkmark.circle") {
            selection = [entry.id]
            withAnimation { editMode = .active }
        }
        Button("Move to binder…", systemImage: "books.vertical") {
            affected = [entry.id]
            sheet = .move
        }
        if !store.library.decks.isEmpty && !DeckCard(entry).isBasic {
            Menu("Add to deck", systemImage: "rectangle.stack.badge.plus") {
                ForEach(store.library.decks) { deck in
                    let card = DeckCard(entry)
                    Button(deck.name) { store.edit { $0.updateDeck(deck.id) { $0.add(card) } } }
                        .disabled(!deck.allows(card) || !deck.canAdd(card, owned: store.library.cards(for: deck).filter { $0.name == card.name }.cardCount))
                }
            }
        }
        Section {
            Button("Add one copy", systemImage: "plus") { store.changeQuantity(entry.id, by: 1) }
            if entry.quantity > 1 {
                Button("Remove one copy", systemImage: "minus") { store.changeQuantity(entry.id, by: -1) }
            }
            conditionMenu([entry.id], current: entry.condition)
            if entry.quantity > 1 {
                Button("Change just some copies…", systemImage: "square.on.square") {
                    affected = [entry.id]
                    sheet = .changeSome
                }
            }
        }
        Section {
            Button("Copy name", systemImage: "doc.on.doc") { UIPasteboard.general.string = entry.name }
            if let url = entry.scryfallURI {
                ShareLink(item: url) { Label("Share", systemImage: "square.and.arrow.up") }
                Link(destination: url) { Label("View on Scryfall", systemImage: "safari") }
            }
        }
        Button("Delete…", systemImage: "trash", role: .destructive) {
            affected = [entry.id]
            confirmingDelete = true
        }
    }

    private func conditionMenu(_ ids: Set<UUID>, current: Condition?) -> some View {
        Menu("Condition", systemImage: "sparkles") {
            ForEach(Condition.allCases, id: \.self) { condition in
                Button {
                    store.edit { $0.change(ids) { $0.condition = condition } }
                    stopSelecting()
                } label: {
                    if condition == current { Label(condition.rawValue, systemImage: "checkmark") } else { Text(condition.rawValue) }
                }
            }
        }
    }

    private func stopSelecting() {
        selection = []
        withAnimation { editMode = .inactive }
    }

    @ViewBuilder private var emptyState: some View {
        if let location, entries.isEmpty {
            ContentUnavailableView {
                Label("No cards in this \(location.kind.rawValue)", systemImage: location.kind.symbol)
            } description: {
                Text("Scan cards straight into it, move them here from your collection, or import a list.")
            } actions: {
                scanButton
                Button("Add by name") { sheet = .add }
                Button("Import a file") { sheet = .importFile }
            }
        } else if entries.isEmpty {
            ContentUnavailableView {
                Label("No cards yet", systemImage: "square.stack")
            } description: {
                Text("Scan cards with the camera, add them by name, or import a file.")
            } actions: {
                Button("Add by name") { sheet = .add }
                Button("Import a file") { sheet = .importFile }
            }
        } else {
            ContentUnavailableView {
                Label("No matching cards", systemImage: "magnifyingglass")
            } actions: {
                if query.activeFilterCount > 0 {
                    Button("Clear filters") { query.clearFilters() }
                }
            }
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            Menu {
                Button("Select cards", systemImage: "checkmark.circle") { withAnimation { editMode = .active } }
                    .disabled(entries.isEmpty)
                if let location {
                    Button("Rename…", systemImage: "pencil") { namePrompt = .rename(location) }
                }
                Button("Import…", systemImage: "square.and.arrow.down") { sheet = .importFile }
                Button("Export…", systemImage: "square.and.arrow.up") { sheet = .export }
                    .disabled(entries.isEmpty)
                Button("Update prices", systemImage: "arrow.clockwise") { Task { await store.refreshPrices() } }
                    .disabled(store.entries.isEmpty || store.isRefreshing)
                Picker("Currency", selection: $currency) {
                    ForEach(Currency.allCases, id: \.self) { Text($0.rawValue) }
                }
                if locationID == nil {
                    Button("About this app", systemImage: "info.circle") { sheet = .about }
                }
            } label: {
                Label("More", systemImage: "ellipsis.circle")
            }
            Menu {
                Picker("Sort by", selection: Binding(get: { query.sort }, set: { field in
                    query.sort = field
                    query.ascending = field.defaultAscending
                })) {
                    ForEach(SortField.allCases, id: \.self) { Text($0.rawValue) }
                }
                Picker("Order", selection: $query.ascending) {
                    Text("Ascending").tag(true)
                    Text("Descending").tag(false)
                }
            } label: {
                Label("Sort", systemImage: "arrow.up.arrow.down")
            }
            Button("Filter", systemImage: query.activeFilterCount > 0
                ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle") { sheet = .filter }
            Button("Add by name", systemImage: "plus") { sheet = .add }
        }
    }

    @ToolbarContentBuilder private func selectionToolbar(_ selected: Set<UUID>, all: Set<UUID>) -> some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button("Done") { stopSelecting() }
        }
        ToolbarItem(placement: .topBarLeading) {
            Button(selected == all ? "Select none" : "Select all") { selection = selected == all ? [] : all }
        }
        ToolbarItemGroup(placement: .bottomBar) {
            Button("Move…") {
                affected = selected
                sheet = .move
            }
            .disabled(selected.isEmpty)
            conditionMenu(selected, current: nil).labelStyle(.titleOnly).disabled(selected.isEmpty)
            Spacer()
            Text("\(selected.count) selected").font(.subheadline)
            Spacer()
            Button("Delete", role: .destructive) {
                affected = selected
                confirmingDelete = true
            }
            .disabled(selected.isEmpty)
        }
    }
}
