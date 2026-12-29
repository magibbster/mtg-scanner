import MTGCore
import SwiftUI

extension CardColor {
    var dotColor: Color {
        switch self {
        case .white: Color(red: 0.98, green: 0.94, blue: 0.75)
        case .blue: Color(red: 0.16, green: 0.47, blue: 0.84)
        case .black: Color(red: 0.16, green: 0.14, blue: 0.15)
        case .red: Color(red: 0.85, green: 0.24, blue: 0.18)
        case .green: Color(red: 0.13, green: 0.55, blue: 0.31)
        }
    }
}

struct ColorDot: View {
    /// Nil for colorless.
    let color: CardColor?
    var size: CGFloat = 12

    var body: some View {
        Circle().fill(color?.dotColor ?? Color(.systemGray3))
            // Keeps white visible in light mode, and black in dark mode.
            .overlay { Circle().strokeBorder(.gray.opacity(0.7), lineWidth: 1) }
            .frame(width: size, height: size)
    }
}

/// A row of dots, or a gray one for colorless.
struct ColorDots: View {
    let colors: [CardColor]
    var size: CGFloat = 12

    var body: some View {
        HStack(spacing: 3) {
            if colors.isEmpty { ColorDot(color: nil, size: size) }
            ForEach(colors, id: \.self) { ColorDot(color: $0, size: size) }
        }
        .accessibilityElement()
        .accessibilityLabel(colors.isEmpty ? "Colorless" : colors.map(\.label).formatted())
    }
}

extension Set<String> {
    /// In the usual order.
    var cardColors: [CardColor] { CardColor.allCases.filter { contains($0.rawValue) } }
}

/// Shows a deck's colors. In a 60-card deck, tapping a dot adds or removes that color.
struct DeckColorPicker: View {
    let deck: Deck
    @Environment(CollectionStore.self) private var store

    var body: some View {
        if deck.format == .commander {
            LabeledContent("Colors") {
                if deck.commander == nil { Text("Choose a commander") } else { ColorDots(colors: deck.colors.cardColors, size: 20) }
            }
        } else {
            let needed = deck.cardColors
            HStack {
                Text("Colors")
                Spacer()
                ForEach(CardColor.allCases, id: \.self) { color in
                    let isOn = deck.colors.contains(color.rawValue)
                    Button {
                        guard !needed.contains(color.rawValue) else { return }
                        store.edit {
                            $0.updateDeck(deck.id) { deck in
                                deck.chosenColors = (deck.chosenColors ?? []).symmetricDifference([color.rawValue])
                            }
                        }
                    } label: {
                        ColorDot(color: color, size: 30)
                            .overlay {
                                if isOn {
                                    Image(systemName: "checkmark").font(.footnote.bold())
                                        .foregroundStyle(color == .white ? .black : .white)
                                }
                            }
                            .opacity(isOn || deck.colors.isEmpty ? 1 : 0.35)
                            .padding(.vertical, 4)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(color.label)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                    .accessibilityHint(needed.contains(color.rawValue) ? "Cards in the deck need this color" : "")
                }
            }
        }
    }
}

/// Keeps a deck to cards the user has.
struct OwnedOnlyToggle: View {
    let deck: Deck
    @Environment(CollectionStore.self) private var store

    var body: some View {
        // A prerelease deck can only use the cards that were opened.
        if deck.format != .prerelease {
            Toggle("Only cards I own", isOn: Binding(get: { deck.usesOnlyOwnedCards }, set: { value in
                store.edit { $0.updateDeck(deck.id) { $0.usesOnlyOwnedCards = value } }
            }))
        }
    }
}
