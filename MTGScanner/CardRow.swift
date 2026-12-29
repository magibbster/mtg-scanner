import MTGCore
import SwiftUI

struct CardRow: View {
    let entry: CollectionEntry
    let currency: Currency
    var location: String?

    var body: some View {
        HStack(spacing: 12) {
            CardThumbnail(url: entry.smallImage)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name).font(.headline)
                Text("\(entry.setName) #\(entry.collectorNumber)")
                    .font(.subheadline).foregroundStyle(.secondary)
                Text(details).font(.caption).foregroundStyle(.secondary)
                if let location { BinderLabel(text: location) }
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 2) {
                PriceText(price: entry.unitPrice(in: currency), currency: currency)
                if entry.quantity > 1 {
                    Text("×\(entry.quantity)").font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var details: String {
        var parts = [entry.rarity.capitalized, entry.condition.rawValue]
        if entry.finish != .nonfoil { parts.append(entry.finish.label) }
        if entry.language != "en" { parts.append(CardLanguage.name(for: entry.language)) }
        return parts.joined(separator: " · ")
    }
}

/// The binder a card is kept in.
struct BinderLabel: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "books.vertical.fill")
            .labelStyle(CompactLabelStyle())
            .font(.caption).foregroundStyle(.tint)
            .accessibilityLabel("Kept in \(text)")
    }
}

struct PriceText: View {
    let price: Decimal?
    let currency: Currency

    var body: some View {
        if let price {
            Text(price, format: .currency(code: currency.rawValue)).monospacedDigit()
        } else {
            Text("No price").foregroundStyle(.secondary)
        }
    }
}

struct CardThumbnail: View {
    let url: URL?
    var width: CGFloat = 46

    var body: some View {
        AsyncImage(url: url) { $0.resizable().scaledToFit() } placeholder: {
            RoundedRectangle(cornerRadius: 3).fill(.quaternary)
        }
        .frame(width: width, height: width * 88 / 63)
        .accessibilityHidden(true)
    }
}

/// "1 card" or "5 cards".
func cardCountText(_ count: Int) -> String {
    "\(count.formatted()) \(count == 1 ? "card" : "cards")"
}
