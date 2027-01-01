import MTGCore
import SwiftUI

/// A card big enough to read.
struct BigCard: View {
    let card: DeckCard
    var hint: String?

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                AsyncImage(url: card.normalImage) { $0.resizable().scaledToFit() } placeholder: {
                    RoundedRectangle(cornerRadius: 12).fill(.quaternary).aspectRatio(63 / 88, contentMode: .fit)
                        .overlay { Text(card.name).font(.headline) }
                }
                .frame(maxWidth: 340)
                .accessibilityLabel("Picture of \(card.name)")
                if let hint { Text(hint).font(.footnote).foregroundStyle(.secondary) }
                VStack(alignment: .leading, spacing: 6) {
                    Text(card.name).font(.headline)
                    Text(card.typeLine).font(.subheadline).foregroundStyle(.secondary)
                    if let text = card.facts?.text, !text.isEmpty { Text(text) }
                }
                .frame(maxWidth: 340, alignment: .leading)
            }
            .frame(maxWidth: .infinity)
            .padding()
        }
        .background(Color(.systemGroupedBackground))
    }
}

/// The cards of a list, to read one after another.
struct CardReading: Identifiable {
    let id = UUID()
    /// Each name only once.
    var cards: [DeckCard]
    /// The one to show first.
    var start: String
}

/// Shows a card of a list big. Swiping goes through the others.
struct CardReadingView: View {
    let reading: CardReading

    @Environment(\.dismiss) private var dismiss
    @State private var current: String

    init(reading: CardReading) {
        self.reading = reading
        _current = State(initialValue: reading.start)
    }

    var body: some View {
        let names = reading.cards.map(\.name)
        NavigationStack {
            CardPages(ids: names, current: Binding(get: { AnyHashable(current) }, set: { current = $0?.base as? String ?? current })) { name in
                guard let card = reading.cards.first(where: { AnyHashable($0.name) == name }) else { return AnyView(EmptyView()) }
                return AnyView(BigCard(card: card))
            }
            .ignoresSafeArea(edges: .bottom)
            .background(Color(.systemGroupedBackground))
            .navigationTitle(current)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if names.count > 1, let index = names.firstIndex(of: current) {
                    ToolbarItem(placement: .topBarLeading) {
                        Text("\(index + 1) of \(names.count)").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                ToolbarItem(placement: .confirmationAction) { Button("Close") { dismiss() } }
            }
        }
    }
}

/// A small picture with a magnifying glass, for cards that can be shown bigger.
struct ReadableThumbnail: View {
    let url: URL?

    var body: some View {
        CardThumbnail(url: url).overlay(alignment: .bottomTrailing) {
            Image(systemName: "plus.magnifyingglass").font(.caption2.bold()).foregroundStyle(.tint)
                .padding(3).background(.background, in: Circle()).offset(x: 4, y: 4)
                .accessibilityHidden(true)
        }
    }
}
