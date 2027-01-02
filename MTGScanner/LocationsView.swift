import MTGCore
import SwiftUI

/// All binders and decks.
struct LocationsView: View {
    private struct Route: Hashable { var id: UUID }
    private struct DeckRoute: Hashable { var id: UUID }

    /// What the menus for a deck or binder open.
    private enum Sheet: Identifiable {
        case suggest(UUID), balance(UUID), settings(Deck), share(URL), makeDeck(Location), export(Location)
        var id: String {
            switch self {
            case .suggest(let id): "suggest \(id)"
            case .balance(let id): "balance \(id)"
            case .settings(let deck): "settings \(deck.id)"
            case .share(let url): "share \(url)"
            case .makeDeck(let binder): "deck \(binder.id)"
            case .export(let binder): "export \(binder.id)"
            }
        }
    }

    @Environment(CollectionStore.self) private var store
    @AppStorage("currency") private var currency = Currency.usd
    @State private var namePrompt: LocationNamePrompt?
    @State private var deleting: Location?
    @State private var deletingDeck: Deck?
    @State private var isMakingDeck = false
    @State private var sheet: Sheet?
    @State private var path = NavigationPath()

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if !store.library.decks.isEmpty {
                    Section("Decks") {
                        ForEach(store.library.decks.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) { row($0) }
                    }
                }
                Section {
                    ForEach(store.locations.sortedByName) { row($0) }
                } header: {
                    Text("Binders")
                } footer: {
                    if let name = store.library.defaultBinder?.name {
                        Text("Cards go in \(name) unless you choose another binder. Press and hold a binder to rename it or make it the default.")
                    }
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) { newButtons }
            .navigationTitle("Binders & Decks")
            .navigationDestination(for: DeckRoute.self) { DeckView(id: $0.id) }
            .navigationDestination(for: Route.self) { CardListView(locationID: $0.id) }
            .navigationDestination(for: CardRoute.self) { CardPager(route: $0) }
            .locationNamePrompt($namePrompt)
            .onChange(of: store.deckToOpen) { _, id in
                guard let id else { return }
                path = NavigationPath([DeckRoute(id: id)])
                store.deckToOpen = nil
            }
            .sheet(isPresented: $isMakingDeck) { DeckSettingsView { path.append(DeckRoute(id: $0)) } }
            .sheet(item: $sheet) { content(of: $0) }
            .confirmationDialog("Delete \(deletingDeck?.name ?? "")?", isPresented: Binding(
                get: { deletingDeck != nil }, set: { if !$0 { deletingDeck = nil } }
            ), titleVisibility: .visible, presenting: deletingDeck) { deck in
                Button("Delete deck", role: .destructive) { store.edit { $0.deleteDeck(deck.id) } }
            } message: { _ in
                Text("Your cards stay in your collection.")
            }
            .confirmationDialog("Delete \(deleting?.name ?? "")?", isPresented: Binding(
                get: { deleting != nil }, set: { if !$0 { deleting = nil } }
            ), titleVisibility: .visible, presenting: deleting) { location in
                Button("Delete \(location.kind.rawValue)", role: .destructive) {
                    store.edit { $0.deleteLocation(location.id) }
                }
            } message: { _ in
                Text("Its cards stay in your collection, in \(store.library.defaultBinder?.name ?? "the default binder").")
            }
        }
    }

    /// Stays in place while the list scrolls under it.
    private var newButtons: some View {
        HStack(spacing: 12) {
            Button { isMakingDeck = true } label: { Label("New deck", systemImage: "plus").frame(maxWidth: .infinity) }
            Button { namePrompt = .new(.binder) } label: { Label("New binder", systemImage: "plus").frame(maxWidth: .infinity) }
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
    }

    @ViewBuilder private func content(of sheet: Sheet) -> some View {
        switch sheet {
        case .suggest(let id): SuggestionsView(deckID: id)
        case .balance(let id): DeckBalanceView(deckID: id)
        case .settings(let deck): DeckSettingsView(deck: deck)
        case .share(let url): ShareSheet(url: url).presentationDetents([.medium, .large]).ignoresSafeArea()
        case .makeDeck(let binder): DeckSettingsView(binder: binder) { path.append(DeckRoute(id: $0)) }
        case .export(let binder):
            let entries = store.library.entries(in: binder.id)
            ExportView(name: binder.name, shown: entries, all: entries, currency: currency, isWholeCollection: false)
        }
    }

    private func row(_ deck: Deck) -> some View {
        let missing = store.library.availability(for: deck).values.reduce(0) { $0 + $1.missing }
        return NavigationLink(value: DeckRoute(id: deck.id)) {
            HStack(spacing: 12) {
                if let commander = deck.commander { CardThumbnail(url: commander.smallImage, width: 36) }
                VStack(alignment: .leading) {
                    Text(deck.name)
                    HStack(spacing: 6) {
                        if !deck.colors.isEmpty { ColorDots(colors: deck.colors.cardColors) }
                        Text("\(deck.format.rawValue), \(deck.cardCount) of \(deck.format.size)").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    if deck.missingCards > 0 {
                        Label("\(deck.missingCards) short", systemImage: "exclamationmark.circle.fill")
                            .accessibilityLabel("\(cardCountText(deck.missingCards)) fewer than usual")
                    }
                    if missing > 0 { Text("Need \(missing)") }
                }
                .font(.caption).foregroundStyle(.orange).labelStyle(CompactLabelStyle())
            }
            .accessibilityElement(children: .combine)
        }
        .swipeActions { Button("Delete") { deletingDeck = deck }.tint(.red) }
        .contextMenu {
            Button("Suggest cards", systemImage: "wand.and.stars") { sheet = .suggest(deck.id) }
            Button("Check the balance", systemImage: "scalemass") { sheet = .balance(deck.id) }
            Section {
                Button("Name and format…", systemImage: "pencil") { sheet = .settings(deck) }
                Button("Duplicate", systemImage: "plus.square.on.square") { store.edit { _ = $0.addDeck(deck) } }
                Button("Export deck list…", systemImage: "square.and.arrow.up") { share(deck.listText, as: deck.name) }
                Button("Export shopping list…", systemImage: "cart") {
                    share(store.library.shoppingText(for: deck), as: "\(deck.name) shopping list")
                }
            }
            Button("Delete…", systemImage: "trash", role: .destructive) { deletingDeck = deck }
        }
    }

    private func share(_ text: String, as title: String) {
        do {
            sheet = .share(try ExportedFile.write(text, title: title, format: .decklist))
        } catch {
            store.errorMessage = "The file couldn't be created. \(error.localizedDescription)"
        }
    }

    private func row(_ location: Location) -> some View {
        let entries = store.library.entries(in: location.id)
        let isDefault = location.id == store.library.defaultBinder?.id
        return NavigationLink(value: Route(id: location.id)) {
            HStack {
                Label {
                    VStack(alignment: .leading) {
                        Text(location.name)
                        if isDefault { Text("Default").font(.caption).foregroundStyle(.secondary) }
                    }
                } icon: {
                    Image(systemName: location.kind.symbol)
                }
                Spacer()
                VStack(alignment: .trailing) {
                    Text(entries.totalValue(in: currency), format: .currency(code: currency.rawValue)).monospacedDigit()
                    Text("\(cardCountText(entries.cardCount))").font(.caption).foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
        }
        .swipeActions {
            if !isDefault { Button("Delete") { deleting = location }.tint(.red) }
            Button("Rename") { namePrompt = .rename(location) }
        }
        .contextMenu {
            Button("Scan cards into this binder", systemImage: "camera.viewfinder") {
                store.scanDestination = location.id
                store.tab = .scan
            }
            Button("Make a deck from this binder", systemImage: "rectangle.stack.badge.plus") { sheet = .makeDeck(location) }
                .disabled(entries.isEmpty)
            Section {
                Button("Rename…", systemImage: "pencil") { namePrompt = .rename(location) }
                Button("Export…", systemImage: "square.and.arrow.up") { sheet = .export(location) }
                    .disabled(entries.isEmpty)
            }
            if !isDefault {
                Button("Make it the default", systemImage: "tray.and.arrow.down") { store.edit { $0.setDefaultBinder(location.id) } }
                Button("Delete…", systemImage: "trash", role: .destructive) { deleting = location }
            }
        }
    }
}

/// Moves cards to a binder. With a single stack, the user can move just some of the copies.
struct MoveView: View {
    let ids: Set<UUID>
    /// Does the move instead of moving whole stacks, for example to move only the copies in a deck.
    var mover: ((inout Library, UUID?) -> Void)?
    /// Called after the move with the place chosen.
    let onMoved: (UUID?) -> Void

    @Environment(CollectionStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var copies: Int?
    @State private var namePrompt: LocationNamePrompt?

    private var single: CollectionEntry? { ids.count == 1 ? ids.first.flatMap(store.entry) : nil }

    var body: some View {
        NavigationStack {
            List {
                if let single, single.quantity > 1 {
                    let count = copies ?? single.quantity
                    Stepper("Copies to move: \(count) of \(single.quantity)",
                            value: Binding(get: { count }, set: { copies = $0 }), in: 1...single.quantity)
                }
                Section {
                    ForEach(store.locations.sortedByName) { destination($0.name, symbol: $0.kind.symbol, id: $0.id) }
                }
                Section {
                    Button("New binder…", systemImage: "plus") { namePrompt = .new(.binder) }
                }
            }
            .navigationTitle("Move to")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .locationNamePrompt($namePrompt) { move(to: $0) }
        }
        .presentationDetents([.medium, .large])
    }

    private func destination(_ name: String, symbol: String, id: UUID?) -> some View {
        let isCurrent = single.map { $0.locationID == id } ?? false
        return Button { move(to: id) } label: {
            HStack {
                Label(name, systemImage: symbol)
                Spacer()
                if isCurrent { Text("Now here").foregroundStyle(.secondary) }
            }
        }
        .foregroundStyle(.primary)
        .disabled(isCurrent)
    }

    private func move(to destination: UUID?) {
        store.edit { library in
            if let mover {
                mover(&library, destination)
            } else if let single, let copies {
                library.move(single.id, copies: copies, to: destination)
            } else {
                library.move(ids, to: destination)
            }
        }
        dismiss()
        onMoved(destination)
    }
}

/// Picks an existing binder. Nil stands for the default one.
struct LocationPicker: View {
    let title: String
    @Binding var selection: UUID?

    @Environment(CollectionStore.self) private var store

    var body: some View {
        Picker(title, selection: Binding(get: { selection ?? store.library.defaultBinder?.id }, set: { selection = $0 })) {
            ForEach(store.locations.sortedByName) { Text($0.name).tag(UUID?.some($0.id)) }
        }
    }
}

enum LocationNamePrompt: Identifiable {
    case new(Location.Kind)
    case rename(Location)

    var id: String { title }

    var title: String {
        switch self {
        case .new(let kind): "New \(kind.rawValue)"
        case .rename(let location): "Rename \(location.name)"
        }
    }
}

extension View {
    /// Asks for a name, then creates or renames. `onDone` gets the id of the binder.
    func locationNamePrompt(_ prompt: Binding<LocationNamePrompt?>, onDone: @escaping (UUID) -> Void = { _ in }) -> some View {
        modifier(LocationNameSheet(prompt: prompt, onDone: onDone))
    }
}

private struct LocationNameSheet: ViewModifier {
    @Binding var prompt: LocationNamePrompt?
    let onDone: (UUID) -> Void

    @Environment(CollectionStore.self) private var store
    @State private var saved: UUID?

    func body(content: Content) -> some View {
        content.sheet(item: $prompt) {
            // The screen below may close too, so wait until this one has.
            guard let id = saved else { return }
            saved = nil
            onDone(id)
        } content: { prompt in
            LocationNameView(prompt: prompt) { save(prompt, as: $0) }
        }
    }

    private func save(_ prompt: LocationNamePrompt, as name: String) {
        switch prompt {
        case .new(let kind):
            saved = store.edit { $0.addLocation(name: name, kind: kind) }
        case .rename(let location):
            store.edit { $0.renameLocation(location.id, to: name) }
            saved = location.id
        }
    }
}

/// A screen of our own, because the text field of a system alert cuts off letters if the user has chosen larger text.
private struct LocationNameView: View {
    let prompt: LocationNamePrompt
    let onSave: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @FocusState private var isEditing: Bool

    init(prompt: LocationNamePrompt, onSave: @escaping (String) -> Void) {
        self.prompt = prompt
        self.onSave = onSave
        var name = ""
        if case .rename(let location) = prompt { name = location.name }
        _name = State(initialValue: name)
    }

    private var isEmpty: Bool { name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $name)
                    .focused($isEditing)
                    .submitLabel(.done)
                    .onSubmit(save)
            }
            .navigationTitle(prompt.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(isEmpty) }
            }
            .onAppear { isEditing = true }
        }
        .presentationDetents([.medium, .large])
    }

    private func save() {
        guard !isEmpty else { return }
        onSave(name)
        dismiss()
    }
}

extension Location.Kind {
    var symbol: String { self == .binder ? "book.closed" : "rectangle.stack" }
}

extension [Location] {
    var sortedByName: [Location] {
        sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
