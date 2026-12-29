import MTGCore
import SwiftUI

/// Finds a card by name, or by set code and number, then lets the user pick the printing they own.
struct AddCardView: View {
    var location: UUID?

    @Environment(CollectionStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var results: [ScryfallCard] = []
    /// The one printing with the set code and number that were typed.
    @State private var exact: ScryfallCard?
    @State private var message: String?
    @State private var isSearching = false

    var body: some View {
        NavigationStack {
            List {
                if let exact {
                    Section(exact.name) {
                        PrintingRow(card: exact) {
                            store.add(exact, location: location)
                            dismiss()
                        }
                    }
                }
                ForEach(results) { card in
                    NavigationLink(value: card) {
                        VStack(alignment: .leading) {
                            Text(card.name)
                            Text(card.typeLine ?? "").font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .overlay {
                if isSearching {
                    ProgressView()
                } else if let message {
                    ContentUnavailableView(message, systemImage: "magnifyingglass")
                } else if results.isEmpty && exact == nil {
                    ContentUnavailableView("Type part of a card's name", systemImage: "magnifyingglass",
                                           description: Text("Or type the set code and number from its bottom left corner, such as HOB 247."))
                }
            }
            .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Card name, or set and number")
            .autocorrectionDisabled()
            .task(id: text) { await search() }
            .navigationTitle("Add a card")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: ScryfallCard.self) { card in
                PrintingsLoader(name: card.name) { printing in
                    store.add(printing, location: location)
                    dismiss()
                }
            }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }

    private func search() async {
        message = nil
        results = []
        exact = nil
        let name = text.trimmingCharacters(in: .whitespaces)
        guard name.count >= 2 else { return isSearching = false }
        isSearching = true
        do {
            // Wait for a pause in typing. Another keystroke cancels this task.
            try await Task.sleep(for: .milliseconds(400))
            if let card = try await store.client.card(setAndNumber: name) {
                guard !Task.isCancelled else { return }
                exact = card
                isSearching = false
                return
            }
            let found = try await store.client.search(name: name)
            guard !Task.isCancelled else { return }
            results = found
        } catch {
            guard !Task.isCancelled else { return }
            message = error.localizedDescription
        }
        isSearching = false
    }
}

private struct PrintingsLoader: View {
    let name: String
    let onPick: (ScryfallCard) -> Void

    @Environment(CollectionStore.self) private var store
    @State private var printings: [ScryfallCard] = []
    @State private var message: String?

    var body: some View {
        PrintingList(printings: printings, onPick: onPick)
            .overlay {
                if let message {
                    ContentUnavailableView(message, systemImage: "exclamationmark.triangle")
                } else if printings.isEmpty {
                    ProgressView()
                }
            }
            .navigationTitle(name)
            .task {
                do { printings = try await store.client.printings(of: name) } catch {
                    if !Task.isCancelled { message = error.localizedDescription }
                }
            }
    }
}

/// All printings of one card. Tapping one picks it.
struct PrintingList: View {
    /// Shown first, under their own heading.
    var likely: [ScryfallCard] = []
    let printings: [ScryfallCard]
    let onPick: (ScryfallCard) -> Void

    var body: some View {
        List {
            if !likely.isEmpty {
                Section("Most likely") { ForEach(likely) { card in PrintingRow(card: card) { onPick(card) } } }
            }
            if !printings.isEmpty {
                Section {
                    ForEach(printings) { card in PrintingRow(card: card) { onPick(card) } }
                } header: {
                    Text(likely.isEmpty ? "Printings" : "Others")
                } footer: {
                    Text("To tell them apart, compare the picture and border, then the number and year in the small print at the bottom of your card.")
                }
            }
        }
    }
}

struct PrintingRow: View {
    let card: ScryfallCard
    let onPick: () -> Void

    @AppStorage("currency") private var currency = Currency.usd

    var body: some View {
        Button(action: onPick) {
            HStack(spacing: 12) {
                CardThumbnail(url: card.normalImage, width: 92)
                VStack(alignment: .leading, spacing: 4) {
                    Text(card.setName).font(.headline)
                    Text("Number \(card.collectorNumber)")
                    Text("\(card.set.uppercased()) · \(String((card.releasedAt ?? "").prefix(4)))")
                    if let artist = card.allArtists.first { Text(artist) }
                    PriceText(price: card.prices.price(for: card.finish(preferring: .nonfoil), in: currency), currency: currency)
                        .foregroundStyle(.primary)
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
        }
        .foregroundStyle(.primary)
    }
}
