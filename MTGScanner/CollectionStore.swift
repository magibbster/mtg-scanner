import Foundation
import MTGCore
import Observation

enum AppTab { case collection, decks, scan }

/// The user's cards, binders and decks, kept in memory and saved shortly after every change.
@MainActor @Observable
final class CollectionStore {
    private(set) var library = Library()
    private(set) var isRefreshing = false
    var errorMessage: String?
    var tab = AppTab.collection
    /// Where to put scanned cards, when another tab opens the scanner.
    var scanDestination: UUID?
    /// A deck to show, when another screen has just made it.
    var deckToOpen: UUID?

    var entries: [CollectionEntry] { library.entries }
    var locations: [Location] { library.locations }

    @ObservationIgnored let client = ScryfallClient()
    @ObservationIgnored private let file = CollectionFile(url: .documentsDirectory.appending(path: "collection.json"))
    @ObservationIgnored private var pendingSave: Task<Void, Never>?
    @ObservationIgnored private var canSave = true

    init() {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-sampleData") {
            library = .sample
            library.setUpDefaultBinder()
            canSave = false
            return
        }
        #endif
        do {
            library = try file.load()
            library.combineIdenticalStacks()
            library.convertDeckLocations()
        } catch {
            // If the old file could not be moved aside, saving would destroy it.
            canSave = !FileManager.default.fileExists(atPath: file.url.path)
            errorMessage = canSave
                ? "Your saved collection couldn't be read. The old file was kept, and a new collection was started."
                : "Your saved collection couldn't be opened, so changes won't be saved. Close the app and open it again."
        }
        library.setUpDefaultBinder()
    }

    @discardableResult
    func add(_ card: ScryfallCard, finish: Finish = .nonfoil, condition: Condition = .nearMint, language: String = "en",
             location: UUID? = nil) -> UUID {
        defer { scheduleSave() }
        return library.add(CollectionEntry(card: card, finish: finish, condition: condition, language: language, locationID: location))
    }

    func entry(_ id: UUID) -> CollectionEntry? {
        entries.first { $0.id == id }
    }

    func update(_ entry: CollectionEntry) {
        edit { $0.update(entry) }
    }

    /// Changes the number owned. The card is removed when none are left.
    func changeQuantity(_ id: UUID, by amount: Int) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        library.entries[index].quantity += amount
        if library.entries[index].quantity <= 0 { library.entries.remove(at: index) }
        scheduleSave()
    }

    func delete(_ ids: Set<UUID>) {
        library.entries.removeAll { ids.contains($0.id) }
        scheduleSave()
    }

    /// Changes binders, decks, or where cards are kept.
    @discardableResult
    func edit<Result>(_ change: (inout Library) -> Result) -> Result {
        // Change a copy, because Swift stops the app if `change` reads the store while it is being modified.
        var changed = library
        let result = change(&changed)
        library = changed
        scheduleSave()
        return result
    }

    /// Replaces everything with a backup.
    func restore(_ backup: Library) {
        edit { library in
            library = backup
            library.convertDeckLocations()
            library.setUpDefaultBinder()
        }
    }

    func refreshPrices() async {
        await refresh(entries)
    }

    /// Scryfall updates prices once a day, so asking more often gains nothing.
    func refreshPricesIfStale() async {
        let yesterday = Date.now.addingTimeInterval(-24 * 60 * 60)
        await refresh(entries.filter { $0.pricesUpdatedAt < yesterday || $0.facts?.text == nil }, quietly: true)
    }

    /// Also refreshes the cards in decks, some of which may not be in the collection.
    private func refresh(_ stale: [CollectionEntry], quietly: Bool = false) async {
        let inDecks = stale.isEmpty ? [] : library.decks.flatMap(\.cards).map(\.scryfallID)
        guard !isRefreshing, !stale.isEmpty else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            let cards = try await client.cards(ids: Set(stale.map(\.scryfallID) + inDecks).sorted())
            library.updatePrices(from: cards)
            scheduleSave()
        } catch {
            if !quietly { errorMessage = "Prices couldn't be updated. \(error.localizedDescription)" }
        }
    }

    private func scheduleSave() {
        pendingSave?.cancel()
        pendingSave = Task {
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { saveNow() }
        }
    }

    func saveNow() {
        guard canSave, pendingSave != nil else { return }
        pendingSave?.cancel()
        do {
            try file.save(library)
            pendingSave = nil
        } catch {
            errorMessage = "Your collection couldn't be saved. \(error.localizedDescription)"
        }
    }
}
