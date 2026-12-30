import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import MTGCore

func makeCard(_ name: String, id: String? = nil, set: String = "dom", number: String = "60", rarity: String = "common",
              type: String = "Instant", mv: Double = 1, colors: [String] = ["U"], finishes: [String] = ["nonfoil", "foil"],
              usd: String? = nil, foil: String? = nil) -> ScryfallCard {
    ScryfallCard(id: id ?? name, name: name, set: set, setName: set.uppercased(), collectorNumber: number, rarity: rarity,
                 typeLine: type, manaValue: mv, colors: colors, finishes: finishes, releasedAt: nil,
                 prices: CardPrices(usd: usd, usdFoil: foil))
}

final class ParserTests: XCTestCase {
    func parse(_ footer: [String], name: String = "Llanowar Elves", extra: [TextLine] = []) -> CardReading {
        CardTextParser.parse([TextLine(name, x: 0.3, y: 0.07), TextLine("Creature — Elf Druid", x: 0.3, y: 0.58)]
            + footer.enumerated().map { TextLine($1, x: 0.2, y: 0.93 + Double($0) * 0.02) } + extra)
    }

    func test2015Layout() {
        XCTAssertEqual(parse(["168/269 C", "DOM • EN Chris Rahn"]),
                       CardReading(name: "Llanowar Elves", setCode: "dom", collectorNumber: "168", language: "en"))
    }

    func test2023Layout() {
        XCTAssertEqual(parse(["R 0057", "MOM • EN"]),
                       CardReading(name: "Llanowar Elves", setCode: "mom", collectorNumber: "57", language: "en"))
    }

    func testMisreadSeparatorAndSingleLine() {
        for text in ["168/269 C DOM · EN", "168/269 C\nDOM ★ EN", "168/269 C DOM EN", "168/269 C DOM* EN"] {
            let reading = parse([text])
            XCTAssertEqual(reading.setCode, "dom", text)
            XCTAssertEqual(reading.collectorNumber, "168", text)
        }
    }

    func testPowerToughnessAndYearAreNotCollectorNumbers() {
        let reading = parse(["™ & © 2023 Wizards of the Coast"], extra: [TextLine("12/12", x: 0.88, y: 0.9)])
        XCTAssertNil(reading.collectorNumber)
        XCTAssertNil(reading.setCode)
        XCTAssertFalse(reading.identifiesPrinting)
    }

    func testOrdinaryWordsAreNotSetCodes() {
        XCTAssertNil(parse(["Illus. Mary Garden"]).setCode)
    }

    func testTokens() {
        XCTAssertEqual(parse(["T 0012", "MOM • EN"]).setCode, "tmom")
        XCTAssertEqual(parse(["001/016 T", "DOM • EN"]).setCode, "tdom")
    }

    func testLanguage() {
        XCTAssertEqual(parse(["168/269 C", "DOM • JP"]).language, "ja")
    }

    func testNameDropsManaCost() {
        XCTAssertEqual(parse([], name: "Lightning Bolt 1 @").name, "Lightning Bolt")
        XCTAssertNil(CardTextParser.parse([TextLine("2", x: 0.9, y: 0.07)]).name)
    }

    func testNameMatching() {
        XCTAssertTrue(NameMatcher.isSame("Lim-Dûl's Vault", "lim duls vault"))
        XCTAssertTrue(NameMatcher.isSame("Llanowar E1ves", "Llanowar Elves"))
        XCTAssertTrue(NameMatcher.isSame("0pt", "Opt"))
        XCTAssertFalse(NameMatcher.isSame("Llanowar Elves", "Llanowar Envoy"))
        XCTAssertFalse(NameMatcher.isSame("Opt", "Llanowar Elves"))
        XCTAssertFalse(NameMatcher.isSame("", "Opt"))
    }
}

final class ScanGateTests: XCTestCase {
    let full = CardReading(name: "Opt", setCode: "dom", collectorNumber: "60", language: "en")

    func testFiresOncePerCard() {
        var gate = ScanGate()
        XCTAssertNil(gate.ingest(full))
        XCTAssertEqual(gate.ingest(full), full)
        for _ in 0..<20 { XCTAssertNil(gate.ingest(full)) }
    }

    func testFiresAgainAfterRemovalOrDifferentCard() {
        var gate = ScanGate()
        _ = gate.ingest(full); _ = gate.ingest(full)
        let other = CardReading(name: "Llanowar Elves", setCode: "dom", collectorNumber: "168")
        XCTAssertNil(gate.ingest(other))
        XCTAssertEqual(gate.ingest(other), other)
        for _ in 0..<3 { XCTAssertNil(gate.ingest(CardReading())) }
        XCTAssertNil(gate.ingest(other))
        XCTAssertEqual(gate.ingest(other), other)
    }

    func testSimilarlyNamedNextCardIsNoticed() {
        var gate = ScanGate()
        _ = gate.ingest(CardReading(name: "Llanowar Elves", setCode: "dom", collectorNumber: "168"))
        _ = gate.ingest(CardReading(name: "Llanowar Elves", setCode: "dom", collectorNumber: "168"))
        let next = CardReading(name: "Llanowar Envoy", setCode: "dom", collectorNumber: "169")
        XCTAssertNil(gate.ingest(next))
        XCTAssertEqual(gate.ingest(next), next)
    }

    func testNameOnlyWaitsForSmallPrint() {
        var gate = ScanGate()
        let nameOnly = CardReading(name: "Opt")
        for _ in 0..<3 { XCTAssertNil(gate.ingest(nameOnly)) }
        XCTAssertEqual(gate.ingest(nameOnly), nameOnly)
    }

    func testIntermittentSmallPrintStillCounts() {
        var gate = ScanGate()
        XCTAssertNil(gate.ingest(full))
        XCTAssertNil(gate.ingest(CardReading(name: "Opt")))
        XCTAssertEqual(gate.ingest(full), full)
    }

    func testNumbersAloneAreEnough() {
        var gate = ScanGate()
        let bare = CardReading(setCode: "hob", collectorNumber: "247", language: "en")
        XCTAssertNil(gate.ingest(bare))
        XCTAssertNil(gate.ingest(bare))
        XCTAssertEqual(gate.ingest(bare), bare)
        for _ in 0..<10 { XCTAssertNil(gate.ingest(bare)) }
        // The name coming into view later is still the same card.
        for _ in 0..<10 { XCTAssertNil(gate.ingest(CardReading(name: "The Arkenstone", setCode: "hob", collectorNumber: "247"))) }
    }

    func testNameThatKeepsChanging() {
        var gate = ScanGate()
        XCTAssertNil(gate.ingest(CardReading(name: "LEGENDARY ARTIFACT", setCode: "hob", collectorNumber: "247")))
        XCTAssertNotNil(gate.ingest(CardReading(name: "J.R.R. TOLKIEN", setCode: "hob", collectorNumber: "247")))
        XCTAssertNil(gate.ingest(CardReading(name: "The Arkenstone", setCode: "hob", collectorNumber: "247")))
    }

    func testOtherLanguagesNeedMoreLooks() {
        let english = CardReading(name: "Hobbit Hole", setCode: "hob", collectorNumber: "184", language: "en")
        var italian = english
        italian.language = "it"
        var gate = ScanGate()
        XCTAssertNil(gate.ingest(italian)) // misread once
        XCTAssertEqual(gate.ingest(english)?.language, "en")
        gate = ScanGate()
        for _ in 0..<3 { XCTAssertNil(gate.ingest(italian)) }
        XCTAssertEqual(gate.ingest(italian)?.language, "it")
    }

    func testLowName() {
        let lines = [TextLine("Lightning Bolt", x: 0.3, y: 0.15)]
        XCTAssertNil(CardTextParser.name(in: lines))
        XCTAssertEqual(CardTextParser.name(in: lines, above: 0.27), "Lightning Bolt")
    }

    func testNextCardWithTheSameBigText() {
        var gate = ScanGate()
        let first = CardReading(name: "J.R.R. TOLKIEN", setCode: "hob", collectorNumber: "247", language: "en")
        let second = CardReading(name: "J.R.R. TOLKIEN", setCode: "hob", collectorNumber: "250", language: "en")
        _ = gate.ingest(first)
        XCTAssertEqual(gate.ingest(first), first)
        XCTAssertNil(gate.ingest(second)) // one misread is not a new card
        XCTAssertNil(gate.ingest(first))
        let results = (0..<6).compactMap { _ in gate.ingest(second) }
        XCTAssertEqual(results, [second])
    }

    func testScanLog() throws {
        func entry(_ name: String) throws -> CollectionEntry {
            let json = #"{"id":"\#(name)","name":"\#(name)","set":"dom","set_name":"Dominaria","collector_number":"60","rarity":"common","prices":{}}"#
            return CollectionEntry(card: try JSONDecoder().decode(ScryfallCard.self, from: Data(json.utf8)), quantity: 2)
        }
        let opt = try entry("Opt"), elves = try entry("Llanowar Elves")
        var log = ScanLog()
        for card in [opt, opt, elves] { log.add(card) }
        log.removeLast(of: opt.id)
        log.removeLast(of: UUID())
        XCTAssertEqual(log.items.map(\.name), ["Opt", "Llanowar Elves"])
        XCTAssertEqual(try JSONDecoder().decode(ScanLog.self, from: JSONEncoder().encode(log)).items.map(\.id), log.items.map(\.id))
        log.startOver()
        XCTAssertTrue(log.items.isEmpty)
        let entries = try [opt, elves, entry("Opt")]
        XCTAssertEqual(entries.cardCount, 6)
        XCTAssertEqual(entries.uniqueCount, 2)
    }

    func testSameCardIsNotAddedTwice() {
        var guardian = RepeatGuard()
        let start = Date(), first = UUID(), second = UUID()
        func time(_ seconds: Double) -> Date { start.addingTimeInterval(seconds) }
        XCTAssertNil(guardian.repeated("a", at: start))
        guardian.didAdd(["a"], to: first, at: start)
        // Losing it for a moment, over and over, is not a second copy.
        for second in 1...10 { guardian.sawCard(at: time(Double(second) * 1.5)) }
        XCTAssertEqual(guardian.repeated("a", at: time(15)), first)
        XCTAssertNil(guardian.repeated("b", at: time(15)))
        // A neighbor is added, and the camera goes back over the first card.
        guardian.didAdd(["b"], to: second, at: time(16))
        XCTAssertEqual(guardian.repeated("b", at: time(17)), second)
        XCTAssertNil(guardian.repeated("a", at: time(17)))
        guardian.didAdd(["a"], to: first, at: time(17))
        XCTAssertEqual(guardian.repeated("b", at: time(18)), second)
        // Taking the card away makes it count again.
        guardian.sawCard(at: time(18))
        guardian.sawCard(at: time(20.5))
        XCTAssertNil(guardian.repeated("a", at: time(20.5)))
    }

    func testCorrectedPrintingIsNotAddedAgain() {
        var guardian = RepeatGuard()
        let start = Date(), stack = UUID()
        guardian.didAdd(["right", "wrong"], to: stack, at: start)
        guardian.sawCard(at: start.addingTimeInterval(1.5))
        guardian.sawCard(at: start.addingTimeInterval(3.2))
        XCTAssertEqual(guardian.repeated("wrong", at: start.addingTimeInterval(3.2)), stack)
    }

    func testSmallPrintIsCollectedPerCard() {
        var gate = ScanGate()
        _ = gate.ingest(CardReading(name: "Opt"), smallPrint: "a")
        _ = gate.ingest(CardReading(name: "Opt"), smallPrint: "b")
        XCTAssertEqual(gate.smallPrint, "a\nb\n")
        _ = gate.ingest(CardReading(name: "Llanowar Elves"), smallPrint: "c")
        XCTAssertEqual(gate.smallPrint, "c\n")
    }

    func testFlickeringNumberIsNotTrusted() {
        var gate = ScanGate()
        var result: CardReading?
        for number in 1...4 {
            result = gate.ingest(CardReading(name: "Opt", setCode: "dom", collectorNumber: "\(number)"))
        }
        XCTAssertEqual(result, CardReading(name: "Opt"))
    }
}

final class CollectionTests: XCTestCase {
    func testIdenticalCardsStackAndDifferentOnesDoNot() {
        var entries: [CollectionEntry] = []
        let card = makeCard("Opt", usd: "0.10", foil: "1.50")
        entries.add(CollectionEntry(card: card))
        entries.add(CollectionEntry(card: card, quantity: 2))
        entries.add(CollectionEntry(card: card, finish: .foil))
        entries.add(CollectionEntry(card: card, condition: .damaged))
        XCTAssertEqual(entries.map(\.quantity), [3, 1, 1])
        XCTAssertEqual(entries.cardCount, 5)
        XCTAssertEqual(entries.totalValue(in: .usd), Decimal(string: "1.90"))
        XCTAssertEqual(entries.unpricedCount(in: .eur), 5)
    }

    func testUnavailableFinishFallsBack() {
        XCTAssertEqual(CollectionEntry(card: makeCard("A", finishes: ["foil"])).finish, .foil)
        XCTAssertEqual(CollectionEntry(card: makeCard("A", finishes: ["nonfoil"]), finish: .foil).finish, .nonfoil)
    }

    func testPriceUpdate() {
        var entries = [CollectionEntry(card: makeCard("Opt", usd: "1")), CollectionEntry(card: makeCard("Gone", usd: "2"))]
        entries.updatePrices(from: [makeCard("Opt", usd: "3")])
        XCTAssertEqual(entries.totalValue(in: .usd), 5)
    }

    let entries = [
        CollectionEntry(card: makeCard("Zap", set: "aaa", number: "10", rarity: "mythic", colors: ["R"], usd: "9.50")),
        CollectionEntry(card: makeCard("Æther", set: "aaa", number: "9", rarity: "common", type: "Artifact Creature", mv: 4, colors: [], usd: "10")),
        CollectionEntry(card: makeCard("Bolt", set: "bbb", rarity: "rare", mv: 2, colors: ["R", "G"])),
    ]

    func names(_ change: (inout CollectionQuery) -> Void) -> [String] {
        var query = CollectionQuery()
        query.sort = .set
        query.ascending = true
        change(&query)
        return query.apply(to: entries, currency: .usd).map(\.name)
    }

    func testSorting() {
        XCTAssertEqual(names { _ in }, ["Æther", "Zap", "Bolt"]) // number 9 before 10
        XCTAssertEqual(names { $0.sort = .price }, ["Zap", "Æther", "Bolt"])
        XCTAssertEqual(names { $0.sort = .price; $0.ascending = false }, ["Æther", "Zap", "Bolt"])
        XCTAssertEqual(names { $0.sort = .rarity; $0.ascending = false }, ["Zap", "Bolt", "Æther"])
        XCTAssertEqual(names { $0.sort = .manaValue }, ["Zap", "Bolt", "Æther"])
    }

    func testCommandersFirst() {
        let entries = ["Bear", "Zur", "Ant", "Arwen"].map { name -> CollectionEntry in
            var card = makeCard(name, type: ["Zur", "Arwen"].contains(name) ? "Legendary Creature — Elf" : "Creature — Elf")
            card.legalities = ["commander": "legal"]
            card.colorIdentity = []
            return CollectionEntry(card: card)
        }
        var query = CollectionQuery()
        query.sort = .commander
        query.ascending = SortField.commander.defaultAscending
        XCTAssertEqual(query.apply(to: entries, currency: .usd).map(\.name), ["Arwen", "Zur", "Ant", "Bear"])
        query.ascending = false
        XCTAssertEqual(query.apply(to: entries, currency: .usd).map(\.name), ["Zur", "Arwen", "Bear", "Ant"])
    }

    func testFilters() {
        XCTAssertEqual(names { $0.colors = [.red] }, ["Zap", "Bolt"])
        XCTAssertEqual(names { $0.colors = [.green]; $0.includeColorless = true }, ["Æther", "Bolt"])
        XCTAssertEqual(names { $0.types = ["Creature"] }, ["Æther"])
        XCTAssertEqual(names { $0.rarities = ["rare", "mythic"]; $0.setCodes = ["aaa"] }, ["Zap"])
        XCTAssertEqual(names { $0.minPrice = 9.75 }, ["Æther"])
        XCTAssertEqual(names { $0.maxPrice = 100 }, ["Æther", "Zap"])
        XCTAssertEqual(names { $0.searchText = " bol " }, ["Bolt"])
    }

    func testClearFiltersKeepsSearchAndSort() {
        var query = CollectionQuery()
        query.searchText = "x"; query.sort = .price; query.colors = [.red]; query.minPrice = 1
        XCTAssertEqual(query.activeFilterCount, 2)
        query.clearFilters()
        XCTAssertEqual(query.activeFilterCount, 0)
        XCTAssertEqual(query.searchText, "x")
        XCTAssertEqual(query.sort, .price)
    }

    func testExport() {
        var entry = CollectionEntry(card: makeCard("Jace, \"Best\"", usd: "1.25", foil: "2.50"), quantity: 2, finish: .foil)
        entry.notes = "line1\nline2"
        let csv = CollectionExporter.export([entry], as: .spreadsheet, currency: .usd)
        XCTAssertTrue(csv.contains("2,\"Jace, \"\"Best\"\"\",DOM,DOM,60,common,Instant,1,U,foil,Near Mint,en,2.5,5,USD,"), csv)
        XCTAssertTrue(csv.contains("\"line1\nline2\""))
        XCTAssertEqual(CollectionExporter.export([entry], as: .moxfield, currency: .usd),
                       "Count,Name,Edition,Condition,Language,Foil,Collector Number\r\n2,\"Jace, \"\"Best\"\"\",dom,Near Mint,English,foil,60\r\n")
        XCTAssertEqual(CollectionExporter.export([entry], as: .decklist, currency: .usd), "2 Jace, \"Best\" (DOM) 60 *F*\n")
    }

    func testLanguageFilter() {
        let entries = ["en", "it", "ja"].map { CollectionEntry(card: makeCard($0, id: $0), language: $0) }
        var query = CollectionQuery()
        query.languages = ["it", "ja"]
        query.sort = .name
        query.ascending = true
        XCTAssertEqual(query.apply(to: entries, currency: .usd).map(\.name), ["it", "ja"])
        XCTAssertEqual(query.activeFilterCount, 1)
        query.clearFilters()
        XCTAssertEqual(query.apply(to: entries, currency: .usd).count, 3)
    }

    func testExportIsSortedByName() {
        let entries = ["Troll", "Óin the Brave", "elf", "Oliphaunt"].map { CollectionEntry(card: makeCard($0, id: $0)) }
        let names = CollectionExporter.export(entries, as: .decklist, currency: .usd).split(separator: "\n").map { $0.dropFirst(2).prefix(3) }
        XCTAssertEqual(names, ["elf", "Óin", "Oli", "Tro"])
    }

    func testFileNamesAreNeverTheSame() {
        var taken: Set<String> = []
        for _ in 0..<3 {
            taken.insert(CollectionExporter.fileName("A/B", format: .spreadsheet, now: Date(timeIntervalSince1970: 0)) { taken.contains($0) })
        }
        XCTAssertEqual(taken.count, 3)
        XCTAssertTrue(taken.allSatisfy { $0.hasPrefix("A-B 19") && $0.hasSuffix(".csv") && !$0.contains(":") }, "\(taken)")
    }

    func testFileRoundTripAndUnreadableFileIsKept() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = CollectionFile(url: folder.appendingPathComponent("collection.json"))
        XCTAssertEqual(try file.load(), Library())
        var library = Library(entries: entries)
        library.move([entries[0].id], to: library.addLocation(name: "Trades", kind: .binder))
        try file.save(library)
        XCTAssertEqual(try file.load(), library)
        try JSONEncoder().encode(entries).write(to: file.url) // as version 1.0 saved it
        XCTAssertEqual(try file.load(), Library(entries: entries))
        try Data("broken".utf8).write(to: file.url)
        XCTAssertThrowsError(try file.load())
        XCTAssertEqual(try file.load(), Library())
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, 1)
    }
}

final class ClientTests: XCTestCase {
    actor Log { var requests: [URLRequest] = []; func add(_ r: URLRequest) { requests.append(r) } }
    let log = Log()

    func client(interval: TimeInterval = 0, _ respond: @escaping @Sendable (String) -> (Int, String)) -> ScryfallClient {
        ScryfallClient(interval: interval) { [log] request in
            await log.add(request)
            let (status, body) = respond(request.url!.path)
            return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
    }

    static func json(_ name: String, id: String = "x") -> String {
        #"{"object":"card","id":"\#(id)","name":"\#(name)","set":"dom","set_name":"Dominaria","collector_number":"60","rarity":"common","cmc":1.0,"type_line":"Instant","colors":["U"],"finishes":["nonfoil","foil"],"prices":{"usd":"0.10","usd_foil":null,"tix":"0.03"},"image_uris":{"small":"https://cards.scryfall.io/s.jpg"}}"#
    }

    func testExactMatch() async throws {
        let client = client { _ in (200, Self.json("Opt")) }
        let match = try await client.identify(CardReading(name: "0pt", setCode: "dom", collectorNumber: "60", language: "en"))
        guard case .exact(let card) = match else { return XCTFail() }
        XCTAssertEqual(card.setName, "Dominaria")
        XCTAssertEqual(card.prices.price(for: .nonfoil, in: .usd), Decimal(string: "0.10"))
        XCTAssertNil(card.prices.price(for: .foil, in: .usd))
        let request = await log.requests[0]
        XCTAssertEqual(request.url?.absoluteString, "https://api.scryfall.com/cards/dom/60")
        XCTAssertNotNil(request.value(forHTTPHeaderField: "User-Agent"))
    }

    func testWrongNumberFallsBackToName() async throws {
        let client = client { path in
            switch path {
            case "/cards/dom/61": (200, Self.json("Something Else Entirely"))
            case "/cards/named": (200, Self.json("Opt"))
            default: (200, #"{"data":[\#(Self.json("Opt", id: "a")),\#(Self.json("Opt", id: "b"))]}"#)
            }
        }
        let match = try await client.identify(CardReading(name: "Opt", setCode: "dom", collectorNumber: "61"))
        guard case .choosePrinting(let likely, let others) = match else { return XCTFail() }
        XCTAssertEqual(likely, [])
        XCTAssertEqual(others.map(\.id), ["a", "b"])
    }

    func testLanguageIsCheckedAgainstTheTitle() async throws {
        let italian = Self.json("Opt").replacingOccurrences(of: #""object""#, with: #""printed_name":"Optare","object""#)
        let client = client { path in path == "/cards/dom/60/it" ? (200, italian) : path == "/cards/dom/60" ? (200, Self.json("Opt")) : (404, "{}") }
        let card = try await client.card(set: "dom", number: "60")
        func language(_ title: String?, _ code: String?) async -> String {
            await client.language(of: card, reading: CardReading(name: title, setCode: "dom", collectorNumber: "60", language: code))
        }
        for (title, code, expected) in [("Opt", "it", "en"), ("Optare", "it", "it"), ("Opt", "de", "en"), (nil, "ja", "ja"), ("Opt", "en", "en"), ("Opt", nil, "en")] {
            let result = await language(title, code)
            XCTAssertEqual(result, expected, "\(title ?? "-") \(code ?? "-")")
        }
        // A title that is neither name means that the number was misread.
        let match = try await client.identify(CardReading(name: "Drago Furioso", setCode: "dom", collectorNumber: "60", language: "it"))
        guard case .choosePrinting = match else { return XCTFail() }
        let right = try await client.identify(CardReading(name: "Optare", setCode: "dom", collectorNumber: "60", language: "it"))
        guard case .exact = right else { return XCTFail() }
    }

    func testNameIsNotTheBiggestText() async throws {
        let client = client { path in path == "/cards/dom/60" ? (200, Self.json("Opt")) : (404, "{}") }
        let reading = CardReading(name: "J.R.R. TOLKIEN", setCode: "dom", collectorNumber: "60", language: "en")
        guard case .exact = try await client.identify(reading, titles: ["J.R.R. TOLKIEN", "Opt"]) else { return XCTFail() }
        // With nothing to confirm it, ask instead of adding a possibly wrong card.
        guard case .choosePrinting(let likely, _) = try await client.identify(reading, titles: ["J.R.R. TOLKIEN"]) else { return XCTFail() }
        XCTAssertEqual(likely.map(\.name), ["Opt"])
    }

    func testTypedSetAndNumber() async throws {
        let client = client { path in path == "/cards/dom/60" ? (200, Self.json("Opt")) : (404, "{}") }
        for text in ["DOM 60", "dom #060", "DOM 0060", " dom 60/269 "] {
            let card = try await client.card(setAndNumber: text)
            XCTAssertEqual(card?.name, "Opt", text)
        }
        for text in ["Opt", "dom 61", "Borrowing 100,000 Arrows"] {
            let card = try await client.card(setAndNumber: text)
            XCTAssertNil(card, text)
        }
    }

    func testErrors() async {
        let missing = client { _ in (404, "{}") }
        do { _ = try await missing.identify(CardReading(name: "Nope")); XCTFail() }
        catch { XCTAssertEqual(error as? ScryfallError, .notFound) }
        let busy = client { _ in (429, "") }
        do { _ = try await busy.search(name: "Opt"); XCTFail() }
        catch { XCTAssertEqual(error as? ScryfallError, .server(429)) }
    }

    func testPriceRefreshIsBatched() async throws {
        let client = client { _ in (200, #"{"data":[\#(Self.json("Opt"))],"not_found":[]}"#) }
        let cards = try await client.cards(ids: (0..<151).map(String.init))
        XCTAssertEqual(cards.count, 3)
        let count = await log.requests.count
        XCTAssertEqual(count, 3)
    }

    func testSameCardIsLookedUpOnceUnlessItFailed() async throws {
        let client = client { path in path == "/cards/dom/60" ? (200, Self.json("Opt")) : (500, "") }
        async let a = client.card(set: "dom", number: "60")
        async let b = client.card(set: "DOM", number: "60")
        _ = try await (a, b)
        var count = await log.requests.count
        XCTAssertEqual(count, 1)
        for _ in 0..<2 { _ = try? await client.card(set: "dom", number: "61") }
        count = await log.requests.count
        XCTAssertEqual(count, 3)
    }

    func testRequestsAreSpacedOut() async throws {
        let client = client(interval: 0.1) { _ in (200, Self.json("Opt")) }
        let start = Date()
        async let a = client.card(set: "dom", number: "1")
        async let b = client.card(set: "dom", number: "2")
        async let c = client.card(set: "dom", number: "3")
        _ = try await (a, b, c)
        XCTAssertGreaterThanOrEqual(Date().timeIntervalSince(start), 0.19)
    }

    func testDoubleFacedCard() throws {
        let json = #"{"id":"d","name":"Front // Back","set":"isd","set_name":"Innistrad","collector_number":"51","rarity":"rare","prices":{},"card_faces":[{"name":"Front","colors":["U"],"image_uris":{"small":"https://x.test/f.jpg"}},{"name":"Back","colors":["R"]}]}"#
        let card = try JSONDecoder().decode(ScryfallCard.self, from: Data(json.utf8))
        XCTAssertEqual(card.allColors, ["U", "R"])
        XCTAssertEqual(card.smallImage?.absoluteString, "https://x.test/f.jpg")
        XCTAssertTrue(NameMatcher.matches("Front", card))
    }
}
