import XCTest
@testable import MTGCore

final class PileTests: XCTestCase {
    private func card(_ name: String, cost: String, set: String = "aaa") -> ScryfallCard {
        var card = makeCard(name, id: "\(name) \(set)", set: set, type: "Creature")
        card.manaCost = cost
        card.colorIdentity = ["W", "U", "B", "R", "G"].filter(cost.contains)
        card.oracleText = ""
        card.legalities = ["standard": "legal"]
        return card
    }

    private func titles(_ piles: [DeckPile]) -> [String] { piles.map { "\($0.title) \($0.count)" } }
    private func names(_ pile: DeckPile) -> [String] { pile.rows.map { "\($0.card.quantity) \($0.card.name) \($0.pieces[0].setCode)" } }

    func testGroupingByColorAndBinder() throws {
        var library = Library()
        library.setUpDefaultBinder()
        let main = try XCTUnwrap(library.defaultBinder?.id)
        let box = library.addLocation(name: "Box", kind: .binder)
        func own(_ card: ScryfallCard, _ copies: Int, _ place: UUID?) { library.add(CollectionEntry(card: card, quantity: copies, locationID: place)) }
        own(card("Zed", cost: "{W}", set: "aaa"), 1, box)
        own(card("Green", cost: "{G}", set: "aaa"), 1, box)
        own(card("Ann", cost: "{W}", set: "bbb"), 1, box)
        own(card("Blue", cost: "{U}", set: "aaa"), 1, box)
        own(card("Blue", cost: "{U}", set: "bbb"), 2, nil)
        own(card("Rock", cost: "{2}"), 9, nil)
        own(card("Gold", cost: "{U}{R}"), 1, nil)
        var deck = Deck(name: "Deck", format: .casual)
        for (name, cost, copies) in [("Zed", "{W}", 1), ("Green", "{G}", 1), ("Ann", "{W}", 1), ("Blue", "{U}", 4), ("Rock", "{2}", 2), ("Gold", "{U}{R}", 2)] {
            deck.add(DeckCard(card(name, cost: cost)), copies: copies)
        }

        let binders = library.piles(of: deck, by: .binder)
        XCTAssertEqual(titles(binders), ["Box 4", "Main binder 5", "Need to buy 2"])
        XCTAssertEqual(names(binders[0]), ["1 Zed aaa", "1 Blue aaa", "1 Green aaa", "1 Ann bbb"]) // set, color, name
        XCTAssertEqual(names(binders[1]), ["1 Gold aaa", "2 Rock aaa", "2 Blue bbb"])
        XCTAssertEqual(names(binders[2]), ["1 Blue ", "1 Gold "])

        let colors = library.piles(of: deck, by: .color)
        XCTAssertEqual(titles(colors), ["White 2", "Blue 4", "Green 1", "Multicolor 2", "Colorless 2"])
        XCTAssertEqual(colors[1].rows.map(\.pieces.count), [3])
        XCTAssertEqual(colors[1].ownedCount, 3)
        XCTAssertEqual(titles(library.piles(of: deck, by: .binder, color: .blue, place: .binder(box))), ["Box 1"])
        XCTAssertEqual(titles(library.piles(of: deck, by: .color, color: .blue)), ["Blue 4", "Multicolor 2"]) // gold is blue too
        XCTAssertEqual(titles(library.piles(of: deck, by: .color, color: .multicolor)), ["Multicolor 2"])
        XCTAssertEqual(titles(library.piles(of: deck, by: .color, place: .binder(main))), ["Blue 2", "Multicolor 1", "Colorless 2"])
        XCTAssertEqual(library.piles(of: deck, by: .type).count, 0)
        // Every copy is somewhere, once.
        XCTAssertEqual(library.pieces(of: deck).reduce(0) { $0 + $1.card.quantity }, 11)

        // Checking a card off in one grouping shows in the other.
        deck.setChecked(true, binders[0].rows[1].ids)
        XCTAssertEqual(binders[0].checkedCount(in: deck), 1)
        XCTAssertEqual(colors[1].checkedCount(in: deck), 1)
        XCTAssertFalse(deck.isChecked(colors[1].rows[0].ids)) // the other copies aren't
        deck.setChecked(true, colors[1].rows[0].ids)
        XCTAssertEqual(binders[1].checkedCount(in: deck), 2)
        XCTAssertFalse(deck.isChecked(binders[2].rows[0].ids)) // nothing to check off for cards to buy
        let saved = try JSONDecoder().decode(Deck.self, from: JSONEncoder().encode(deck))
        XCTAssertEqual(saved, deck)
        // A copy of the deck starts without checks, and so does a card that's taken out and put back.
        let copy = library.addDeck(deck)
        XCTAssertEqual(library.deck(copy)?.hasChecks, false)
        deck.setQuantity(0, of: "Blue")
        XCTAssertFalse(deck.hasChecks)
        // The deck's own binder comes first, even if another one has more.
        deck = Deck(name: "Blue", format: .casual)
        deck.add(DeckCard(card("Blue", cost: "{U}")), copies: 2)
        XCTAssertEqual(titles(library.piles(of: deck, by: .binder)), ["Main binder 2"])
        deck.poolIDs = [box]
        XCTAssertEqual(titles(library.piles(of: deck, by: .binder)), ["Box 1", "Main binder 1"])
    }

    func testCommanderAndCardsInTwoBinders() throws {
        var library = Library()
        library.setUpDefaultBinder()
        let box = library.addLocation(name: "Box", kind: .binder)
        func own(_ card: ScryfallCard, _ copies: Int, _ place: UUID?) { library.add(CollectionEntry(card: card, quantity: copies, locationID: place)) }
        own(card("Boss", cost: "{W}{U}"), 1, box)
        own(card("Twice", cost: "{U}", set: "aaa"), 2, box)
        own(card("Twice", cost: "{U}", set: "bbb"), 1, nil)
        own(card("Once", cost: "{W}"), 1, nil)
        var deck = Deck(name: "Deck", format: .commander)
        deck.lead(with: DeckCard(card("Boss", cost: "{W}{U}")))
        deck.add(DeckCard(card("Twice", cost: "{U}")))
        deck.add(DeckCard(card("Once", cost: "{W}")))

        // The card that's in two binders is under both, and counts once in the deck.
        let piles = library.piles(of: deck, by: .binder)
        XCTAssertEqual(titles(piles), ["Box 1", "Main binder 2"])
        XCTAssertEqual(names(piles[1]), ["1 Once aaa", "1 Twice bbb"])
        XCTAssertEqual(piles[1].rows[1].pieces[0].elsewhere, [.binder(box)])
        XCTAssertEqual(piles[0].rows[0].pieces[0].elsewhere, [.binder(library.defaultBinder?.id)])
        XCTAssertEqual(library.pieces(of: deck).map(\.card.name), ["Twice", "Once"]) // no commander
        XCTAssertEqual(titles(library.piles(of: deck, by: .color)), ["White 1", "Blue 1"])
        XCTAssertEqual(titles(library.piles(of: deck, by: .color, place: .binder(library.defaultBinder?.id))), ["White 1", "Blue 1"])
        // Getting it from either place is enough.
        deck.setChecked(true, piles[1].rows[1].ids)
        XCTAssertEqual(piles.map { $0.checkedCount(in: deck) }, [1, 1])
        deck.setChecked(false, piles[0].rows[0].ids)
        XCTAssertFalse(deck.hasChecks)
        // A place without enough copies isn't an alternative.
        deck = Deck(name: "Two", format: .casual)
        deck.add(DeckCard(card("Twice", cost: "{U}")), copies: 2)
        XCTAssertEqual(titles(library.piles(of: deck, by: .binder)), ["Box 2"])
    }

    func testDefaultBinder() throws {
        // Cards from earlier versions, one of them in a binder.
        var library = Library()
        let box = library.addLocation(name: "Box", kind: .binder)
        library.add(CollectionEntry(card: makeCard("Opt"), quantity: 2))
        library.add(CollectionEntry(card: makeCard("Opt"), quantity: 1, locationID: box))
        XCTAssertNil(library.defaultBinder)
        library.setUpDefaultBinder()
        let main = try XCTUnwrap(library.defaultBinder?.id)
        func count(_ place: UUID?) -> Int { library.entries.filter { $0.locationID == place }.cardCount }
        XCTAssertEqual([count(main), count(box), count(nil)], [2, 1, 0])
        library.setUpDefaultBinder()
        XCTAssertEqual(library.locations.count, 2)

        library.renameLocation(main, to: "Long box")
        library.add(CollectionEntry(card: makeCard("Opt")))
        library.add([ImportedCard(row: ImportRow(name: "Opt"), card: makeCard("Opt"), isExactPrinting: true)], to: nil)
        XCTAssertEqual(count(main), 4)
        let stack = try XCTUnwrap(library.entries.first { $0.locationID == main }?.id)
        library.move(stack, copies: 1, to: box)
        XCTAssertEqual([count(main), count(box)], [3, 2])
        library.deleteLocation(main) // it can't be
        XCTAssertEqual(library.defaultBinder?.name, "Long box")
        let saved = try JSONDecoder().decode(Library.self, from: JSONEncoder().encode(library))
        XCTAssertEqual(saved.defaultBinder?.id, main)

        library.setDefaultBinder(box)
        library.deleteLocation(main)
        XCTAssertEqual([count(box), count(nil)], [5, 0])
        XCTAssertEqual(library.entries.count, 1)

        // A binder that already has the name is used.
        var named = Library()
        let old = named.addLocation(name: "main binder", kind: .binder)
        named.setUpDefaultBinder()
        XCTAssertEqual(named.defaultBinder?.id, old)
    }
}
