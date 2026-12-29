import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import MTGCore

final class LibraryTests: XCTestCase {
    func testMovingSomeCopiesSplitsAndMovingBackMerges() {
        var library = Library()
        let deck = library.addLocation(name: "Burn", kind: .deck)
        let id = library.add(CollectionEntry(card: makeCard("Bolt"), quantity: 4))
        library.move(id, copies: 3, to: deck)
        XCTAssertEqual(library.entries.map(\.quantity), [1, 3])
        XCTAssertEqual(library.entries(in: deck).cardCount, 3)
        XCTAssertEqual(Set(library.entries.map(\.id)).count, 2)
        library.move([library.entries[1].id], to: nil)
        XCTAssertEqual(library.entries.map(\.quantity), [4])
        library.move([id], to: nil) // already there
        XCTAssertEqual(library.entries.map(\.quantity), [4])
    }

    func testMovingTheCardsOfADeck() {
        var library = Library()
        let trades = library.addLocation(name: "Trades", kind: .binder)
        let box = library.addLocation(name: "Box", kind: .binder)
        library.add(CollectionEntry(card: makeCard("Bolt"), quantity: 3, locationID: trades))
        library.add(CollectionEntry(card: makeCard("Bolt"), quantity: 2))
        library.add(CollectionEntry(card: makeCard("Opt"), quantity: 2, locationID: box))
        library.add(CollectionEntry(card: makeCard("Shock")))
        func count(_ name: String, _ place: UUID?) -> Int { library.entries.filter { $0.name == name && $0.locationID == place }.cardCount }

        var deck = Deck(name: "Burn", format: .standard)
        deck.add(DeckCard(makeCard("Bolt"), quantity: 3), copies: 3)
        deck.add(DeckCard(makeCard("Opt"), quantity: 1))
        deck.add(DeckCard(makeCard("Missing"), quantity: 1))
        library.move(["Bolt", "Opt", "Missing"], of: deck, to: box)
        XCTAssertEqual([count("Bolt", box), count("Bolt", nil), count("Bolt", trades)], [3, 0, 2]) // loose ones first
        XCTAssertEqual(count("Opt", box), 2) // enough there already
        XCTAssertEqual(count("Shock", nil), 1)
        XCTAssertEqual(library.entries.cardCount, 8)
        library.move(["Bolt"], of: deck, to: nil)
        XCTAssertEqual(count("Bolt", nil), 3)
    }

    func testDeletingLocationKeepsCardsAndNotes() {
        var library = Library()
        let deck = library.addLocation(name: "Burn", kind: .deck)
        library.add(CollectionEntry(card: makeCard("Bolt")))
        var noted = CollectionEntry(card: makeCard("Bolt"), quantity: 2, locationID: deck)
        noted.notes = "signed"
        library.add(noted)
        library.deleteLocation(deck)
        XCTAssertEqual(library.locations, [])
        XCTAssertEqual(library.entries.map(\.quantity), [3])
        XCTAssertEqual(library.entries[0].notes, "signed")
        library.add(CollectionEntry(card: makeCard("Opt"), locationID: deck))
        XCTAssertNil(library.entries[1].locationID)
    }

    func testChangingSeveralStacksCombinesIdenticalOnes() {
        var library = Library()
        let first = library.add(CollectionEntry(card: makeCard("Bolt")))
        library.add(CollectionEntry(card: makeCard("Bolt"), quantity: 2, condition: .damaged))
        library.add(CollectionEntry(card: makeCard("Opt")))
        library.change([first]) { $0.condition = .damaged }
        XCTAssertEqual(library.entries.map(\.name).sorted(), ["Bolt", "Opt"])
        XCTAssertEqual(library.entries.first { $0.name == "Bolt" }?.quantity, 3)
    }

    func testSwitchingToFoilCombinesWithTheFoilStack() {
        var library = Library()
        let card = makeCard("Bolt", usd: "1", foil: "5")
        library.add(CollectionEntry(card: card, quantity: 2, finish: .foil))
        library.add(CollectionEntry(card: card, quantity: 3, condition: .damaged))
        let regular = library.add(CollectionEntry(card: card))
        var edited = library.entries[2]
        edited.finish = .foil
        library.update(edited)
        XCTAssertEqual(library.entries.count, 2)
        XCTAssertEqual(library.entries.last?.id, regular)
        XCTAssertEqual(library.entries.last?.quantity, 3)
        edited = library.entries[1]
        edited.quantity = 5
        library.update(edited)
        XCTAssertEqual(library.entries.map(\.quantity), [3, 5])
    }

    func testChangingJustSomeCopies() {
        var library = Library()
        let id = library.add(CollectionEntry(card: makeCard("Bolt"), quantity: 4))
        library.change(id, copies: 1, finish: .foil, condition: .nearMint, language: "en")
        XCTAssertEqual(library.entries.map(\.quantity), [3, 1])
        XCTAssertEqual(library.entries.map(\.finish), [.nonfoil, .foil])
        library.change(id, copies: 2, finish: .foil, condition: .nearMint, language: "en") // joins the first foil
        XCTAssertEqual(library.entries.map(\.quantity), [1, 3])
        library.change(id, copies: 1, finish: .nonfoil, condition: .nearMint, language: "en") // nothing different
        XCTAssertEqual(library.entries.map(\.quantity), [1, 3])
        library.change(id, copies: 1, finish: .foil, condition: .nearMint, language: "en") // the last one
        XCTAssertEqual(library.entries.map(\.quantity), [4])
        XCTAssertEqual(library.entries[0].id, id)
    }

    func testLeftoverIdenticalStacksAreCombined() {
        var library = Library(entries: [CollectionEntry(card: makeCard("Bolt")), CollectionEntry(card: makeCard("Opt")),
                                        CollectionEntry(card: makeCard("Bolt"), quantity: 2)])
        library.combineIdenticalStacks()
        XCTAssertEqual(library.entries.map(\.quantity), [3, 1])
    }

    func testProfileExpiry() {
        let plist = #"<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>ExpirationDate</key><date>2027-01-03T10:00:00Z</date></dict></plist>"#
        let signed = Data([0x30, 0x82, 0xFF, 0x00]) + Data(plist.utf8) + Data([0xA0, 0x00, 0xFE])
        XCTAssertEqual(ProvisioningProfile.expiry(in: signed), ISO8601DateFormatter().date(from: "2027-01-03T10:00:00Z"))
        XCTAssertNil(ProvisioningProfile.expiry(in: Data([1, 2, 3])))
    }

    func testNamesStayDistinct() {
        var library = Library()
        let first = library.addLocation(name: " Burn ", kind: .deck)
        library.addLocation(name: "burn", kind: .deck)
        library.addLocation(name: "Burn", kind: .binder)
        library.addLocation(name: "", kind: .binder)
        XCTAssertEqual(library.locations.map(\.name), ["Burn", "burn 2", "Burn", "New binder"])
        library.renameLocation(first, to: "BURN")
        XCTAssertEqual(library.location(first)?.name, "BURN")
    }

    func testLocationFilter() {
        var library = Library()
        let deck = library.addLocation(name: "Burn", kind: .deck)
        library.add(CollectionEntry(card: makeCard("Bolt"), locationID: deck))
        library.add(CollectionEntry(card: makeCard("Opt")))
        var query = CollectionQuery()
        query.locations = [deck]
        XCTAssertEqual(query.apply(to: library.entries, currency: .usd).map(\.name), ["Bolt"])
        query.locations = [nil]
        XCTAssertEqual(query.apply(to: library.entries, currency: .usd).map(\.name), ["Opt"])
        XCTAssertEqual(query.activeFilterCount, 1)
    }
}

final class ImporterTests: XCTestCase {
    func testBackupRoundTrip() throws {
        let day = Date(timeIntervalSince1970: 1_700_006_400) // midnight UTC, because files store only the day
        let card = makeCard("Jace, \"Best\"", id: "11bf83bb-c95b-4b4f-9a56-ce7a1816307a", usd: "1")
        var library = Library()
        let deck = library.addLocation(name: "Mono, Blue", kind: .deck)
        var entry = CollectionEntry(card: card, quantity: 3, finish: .foil, condition: .damaged, language: "ja", locationID: deck, now: day)
        entry.notes = "one\ntwo"
        library.add(entry)
        var later = CollectionEntry(card: card, now: day)
        later.addedAt = day.addingTimeInterval(3_723)
        library.add(later)

        let csv = CollectionExporter.export(library.entries, as: .spreadsheet, currency: .usd, locations: library.locations)
        let parsed = try CollectionImporter.parse(Data(csv.utf8))
        XCTAssertEqual(parsed.unreadable, [])
        var restored = Library()
        restored.add(parsed.rows.map { ImportedCard(row: $0, card: card, isExactPrinting: true) }, to: nil, now: day)

        XCTAssertEqual(restored.locations.map(\.name), ["Mono, Blue"])
        XCTAssertEqual(restored.locations.map(\.kind), [.deck])
        XCTAssertEqual(restored.entries.map { restored.location($0.locationID)?.name }, ["Mono, Blue", nil])
        for (new, old) in zip(restored.entries, library.entries) {
            var new = new
            new.id = old.id
            new.locationID = old.locationID
            XCTAssertEqual(new, old)
        }
    }

    func testOurOtherFormats() throws {
        let entry = CollectionEntry(card: makeCard("Opt"), quantity: 2, finish: .etched, condition: .heavilyPlayed)
        XCTAssertEqual(entry.finish, .nonfoil)
        let foil = CollectionEntry(card: makeCard("Opt"), quantity: 2, finish: .foil, condition: .heavilyPlayed)
        for format in [ExportFormat.moxfield, .decklist] {
            let row = try CollectionImporter.parse(Data(CollectionExporter.export([foil], as: format, currency: .usd).utf8)).rows[0]
            XCTAssertEqual([row.name, row.setCode, row.collectorNumber], ["Opt", "dom", "60"])
            XCTAssertEqual(row.quantity, 2)
            XCTAssertEqual(row.finish, .foil)
        }
    }

    func testOtherAppsCSV() {
        let semicolons = CollectionImporter.parse("\u{FEFF}\"sep=;\"\r\nCard Name;Set;Qty;Printing;Condition;Folder Name\r\nOpt;Dominaria;2;Normal;LightlyPlayed;Box\r\n;;;;;\r\nBad;x;zero;;;\r\n")
        XCTAssertEqual(semicolons.rows.count, 1)
        XCTAssertNil(semicolons.rows[0].setCode)
        XCTAssertEqual(semicolons.rows[0].condition, .lightlyPlayed)
        XCTAssertEqual(semicolons.rows[0].locationName, "Box")
        XCTAssertEqual(semicolons.unreadable, ["Bad;x;zero;;;"])
        let manabox = CollectionImporter.parse("Name,Set code,Set name,Collector number,Foil,Quantity,Scryfall ID,Condition,Language,Binder Name,Binder Type\nOpt,DOM,Dominaria,60,foil,1,not-an-id,near_mint,ja,Blue,deck").rows[0]
        XCTAssertNil(manabox.scryfallID)
        XCTAssertEqual(manabox.setCode, "dom")
        XCTAssertEqual(manabox.finish, .foil)
        XCTAssertEqual(manabox.language, "ja")
        XCTAssertEqual(manabox.locationKind, .deck)
    }

    func testTextList() {
        let parsed = CollectionImporter.parse("""
        About
        Name My Deck

        Deck
        4 Lightning Bolt (M10) 146
        2x Opt
        Borrowing 100,000 Arrows
        1 Fire // Ice [MH2]
        1 Erase (Not the Urza's Legacy One)
        // a comment
        Sideboard:
        SB: 1 Jace, the Mind Sculptor *F*
        99999 Island
        """)
        XCTAssertEqual(parsed.rows.map(\.name), ["Lightning Bolt", "Opt", "Borrowing 100,000 Arrows", "Fire // Ice",
                                                 "Erase (Not the Urza's Legacy One)", "Jace, the Mind Sculptor"])
        XCTAssertEqual(parsed.rows.map(\.quantity), [4, 2, 1, 1, 1, 1])
        XCTAssertEqual(parsed.rows.map(\.setCode), ["m10", nil, nil, "mh2", nil, nil])
        XCTAssertEqual(parsed.rows[0].collectorNumber, "146")
        XCTAssertEqual(parsed.rows[5].finish, .foil)
        XCTAssertEqual(parsed.unreadable, ["99999 Island"])
    }

    func testUnusableFiles() {
        XCTAssertThrowsError(try CollectionImporter.parse(Data([0x50, 0x4B, 0, 0, 1]))) { XCTAssertEqual($0 as? ImportError, .notText) }
        XCTAssertThrowsError(try CollectionImporter.parse(Data())) { XCTAssertEqual($0 as? ImportError, .noCards) }
        XCTAssertEqual(CollectionImporter.condition("Good (Lightly Played)"), .lightlyPlayed)
        XCTAssertEqual(CollectionImporter.finish("non-foil"), .nonfoil)
    }

    func testImportDestinationAndReplace() {
        var library = Library(entries: [CollectionEntry(card: makeCard("Old"))])
        let binder = library.addLocation(name: "Blue", kind: .binder)
        var filed = ImportRow(name: "Opt")
        filed.locationName = "blue"
        let items = [filed, ImportRow(name: "Opt")].map { ImportedCard(row: $0, card: makeCard("Opt"), isExactPrinting: true) }
        library.add(items, to: nil)
        XCTAssertEqual(library.entries.map(\.name), ["Old", "Opt", "Opt"])
        XCTAssertEqual(library.entries.map(\.locationID), [nil, binder, nil])
        library.add(items, to: binder, replacingAll: true)
        XCTAssertEqual(library.entries.map(\.quantity), [2])
        XCTAssertEqual(library.locations.count, 1)
    }

    func testResolveFallsBackAndReportsMissing() async throws {
        // Answers like Scryfall: only cards it knows, in no useful order.
        let known = [ClientTests.json("Opt", id: "11bf83bb-c95b-4b4f-9a56-ce7a1816307a")]
        let client = ScryfallClient(interval: 0) { request in
            let body = String(decoding: request.httpBody!, as: UTF8.self)
            let hit = body.lowercased().contains("opt") || body.contains(#""60""#)
            return (Data(#"{"data":[\#(hit ? known.joined(separator: ",") : "")]}"#.utf8),
                    HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        var exact = ImportRow(name: "Opt"); exact.setCode = "dom"; exact.collectorNumber = "60"
        var wrongNumber = ImportRow(name: "Shock"); wrongNumber.setCode = "dom"; wrongNumber.collectorNumber = "60"
        let (found, missing) = try await client.resolve([wrongNumber, ImportRow(name: "OPT"), exact])
        XCTAssertEqual(found.map(\.isExactPrinting), [false, true])
        XCTAssertEqual(missing, [wrongNumber])
    }
}
