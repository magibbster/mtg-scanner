#if DEBUG
import Foundation
import MTGCore

extension Library {
    /// Used instead of the saved collection when launched with `-sampleData`, for the UI test.
    static var sample: Library {
        func card(_ name: String, _ number: String, _ type: String, _ colors: [String], _ usd: String, _ text: String) -> ScryfallCard {
            let json: [String: Any] = [
                "id": "sample-\(number)", "name": name, "set": "dom", "set_name": "Dominaria", "collector_number": number,
                "rarity": "common", "type_line": type, "cmc": 1, "colors": colors, "finishes": ["nonfoil", "foil"],
                "prices": ["usd": usd], "oracle_text": text, "mana_cost": colors.map { "{\($0)}" }.joined(), "color_identity": colors,
                "legalities": ["standard": name == "Shivan Fire" ? "not_legal" : "legal", "commander": "legal"],
            ]
            return try! JSONDecoder().decode(ScryfallCard.self, from: JSONSerialization.data(withJSONObject: json))
        }
        var library = Library()
        library.add(CollectionEntry(card: card("Llanowar Elves", "168", "Creature — Elf Druid", ["G"], "0.46", "{T}: Add {G}."), quantity: 4))
        library.add(CollectionEntry(card: card("Opt", "60", "Instant", ["U"], "0.10", "Scry 1.\nDraw a card.")))
        library.add(CollectionEntry(card: card("Shivan Fire", "142", "Instant", ["R"], "0.05", "Shivan Fire deals 2 damage to target creature."), quantity: 2))
        library.addLocation(name: "Trade binder", kind: .binder)
        if ProcessInfo.processInfo.environment["FULL_DECK"] != nil {
            var deck = Deck(name: "Full deck", format: .casual)
            for index in 1...10 {
                deck.add(DeckCard(card("Test Elf \(index)", "9\(index)", "Creature — Elf", ["G"], "0.10", "Test card \(index).")), copies: 4)
            }
            deck.chosenColors = ["G", "R"]
            library.addDeck(deck)
        }
        if ProcessInfo.processInfo.environment["CHECKLIST"] != nil {
            // A commander, a card of two colors, and a card that's in two binders.
            let boss = card("Test Boss", "901", "Legendary Creature — Elf", ["U", "G"], "1.00", "Test boss.")
            let gold = card("Test Gold", "902", "Creature — Elf", ["U", "G"], "0.10", "Test gold.")
            let trades = library.locations[0].id
            library.add(CollectionEntry(card: boss))
            library.add(CollectionEntry(card: gold))
            library.add(CollectionEntry(card: card("Opt", "60", "Instant", ["U"], "0.10", "Scry 1.\nDraw a card."), locationID: trades))
            var deck = Deck(name: "Checklist", format: .commander)
            deck.lead(with: DeckCard(boss))
            deck.add(DeckCard(gold))
            for entry in library.entries where entry.locationID == nil && ["Opt", "Llanowar Elves"].contains(entry.name) { deck.add(DeckCard(entry)) }
            library.addDeck(deck)
        }
        return library
    }
}
#endif
