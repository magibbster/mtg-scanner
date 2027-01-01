import XCTest
@testable import MTGCore

final class DeckTests: XCTestCase {
    private func card(_ name: String, _ quantity: Int = 1, cost: String = "{1}{G}", identity: [String] = ["G"], type: String = "Creature — Elf",
                      mv: Double = 2, legal: [String] = ["standard", "commander"], text: String = "", usd: String? = nil) -> DeckCard {
        var card = makeCard(name, type: type, mv: mv, usd: usd)
        card.manaCost = cost
        card.colorIdentity = identity
        card.oracleText = text
        card.legalities = ["standard": "not_legal", "commander": "not_legal"].merging(legal.map { ($0, "legal") }, uniquingKeysWith: { $1 })
        return DeckCard(card, quantity: quantity)
    }

    private func lands(_ deck: Deck) -> [String: Int] {
        Dictionary(uniqueKeysWithValues: deck.basics.map { ($0.land.rawValue, $0.count) })
    }

    func testLandsFollowTheColors() {
        var deck = Deck(name: "Two colors", format: .standard)
        XCTAssertEqual(lands(deck), [:])
        for index in 0..<6 { deck.add(card("Green \(index)", cost: "{1}{G}{G}", mv: 3), copies: 4) }
        for index in 0..<3 { deck.add(card("Black \(index)", cost: "{2}{B}", identity: ["B"], mv: 3), copies: 4) }
        XCTAssertEqual(deck.recommendedLands, 25)
        XCTAssertEqual(lands(deck), ["Forest": 19, "Swamp": 5]) // 24, to make 60 cards
        XCTAssertEqual(deck.cardCount, 60)
        // Special lands replace basics, and basics that are added change nothing.
        deck.add(card("Mirkwood", type: "Land", mv: 0), copies: 4)
        deck.add(card("Forest", type: "Basic Land — Forest", mv: 0), copies: 9)
        XCTAssertEqual(lands(deck).values.reduce(0, +), 20)
        XCTAssertEqual(deck.landCount, 24)
        // Unless the user chooses them.
        deck.chosenBasics = ["Forest": 10]
        deck.add(card("Swamp", type: "Basic Land — Swamp", mv: 0), copies: 2)
        XCTAssertEqual(lands(deck), ["Forest": 10, "Swamp": 2])
        XCTAssertTrue(deck.problems.contains { $0.text.hasPrefix("16 lands is low. About 25") }, "\(deck.problems)")
    }

    func testSplitColorsAndSmallShares() {
        var deck = Deck(name: "Hybrid", format: .casual)
        deck.add(card("Nori", cost: "{1}{R/W}", identity: ["R", "W"]), copies: 4)
        XCTAssertEqual(lands(deck), ["Plains": 12, "Mountain": 12])
        for index in 0..<9 { deck.add(card("Red \(index)", cost: "{R}{R}{R}", identity: ["R"]), copies: 4) }
        deck.add(card("Splash", cost: "{U}", identity: ["U"]))
        XCTAssertEqual(lands(deck)["Island"], 1) // a color is never left without a land
        XCTAssertEqual(lands(deck).values.reduce(0, +), deck.recommendedLands)
    }

    func testCommanderRules() {
        var deck = Deck(name: "Wolves", format: .commander)
        XCTAssertTrue(deck.problems.contains { $0.text == "Choose a commander." })
        deck.lead(with: card("The Chief Warg", cost: "{2}{B}{G}", identity: ["B", "G"], type: "Legendary Creature — Wolf", mv: 4))
        XCTAssertEqual(deck.commander?.facts?.canBeCommander, true)
        XCTAssertEqual(lands(deck), ["Swamp": 19, "Forest": 18])
        for index in 0..<62 { deck.add(card("Bear \(index)", cost: "{2}{G}", mv: 3)) }
        XCTAssertEqual(deck.recommendedLands, 38)
        XCTAssertEqual(deck.landCount, 37) // to make 100 cards
        XCTAssertEqual(deck.problems, [])
        for index in 62..<65 { deck.add(card("Bear \(index)", cost: "{2}{G}", mv: 3)) }
        XCTAssertEqual(deck.problems, [DeckProblem(isBroken: true, text: "Take out 4 cards.")])
        XCTAssertEqual(deck.missingCards, 0)
        for index in 62..<65 { deck.setQuantity(0, of: "Bear \(index)") }

        deck.setQuantity(2, of: "Bear 1")
        deck.add(card("Bolt", cost: "{R}", identity: ["R"], type: "Instant"))
        deck.add(card("Banned", legal: []))
        let texts = deck.problems.filter(\.isBroken).map(\.text)
        XCTAssertEqual(texts.prefix(3), ["Not in your commander's colors: Bolt.", "Not allowed in Commander: Banned.", "Too many copies: Bear 1."])
        XCTAssertNil(lands(deck)["Mountain"])
        deck.setQuantity(0, of: "The Chief Warg")
        XCTAssertNil(deck.commanderName)
    }

    func testColorsFollowTheCards() {
        var deck = Deck(name: "Colors", format: .standard)
        let red = card("Red", cost: "{1}{R}", identity: ["R"]), green = card("Green")
        let both = card("Both", cost: "{R}{G}", identity: ["R", "G"]), either = card("Either", cost: "{R/W}", identity: ["R", "W"])
        let plain = card("Plain", cost: "{3}", identity: []), old = card("Old", cost: "{R}", identity: ["R"], legal: ["commander"])
        XCTAssertTrue([red, green, both, either, plain].allSatisfy(deck.allows))
        XCTAssertFalse(deck.allows(old))
        deck.add(red)
        XCTAssertEqual(deck.colors, ["R"])
        XCTAssertEqual([red, green, both, either, plain].map(deck.allows), [true, false, false, true, true])
        deck.chosenColors = ["G"]
        XCTAssertEqual(deck.colors, ["R", "G"])
        XCTAssertEqual(deck.cardColors, ["R"])
        XCTAssertTrue(deck.allows(both))
        deck.add(either)
        XCTAssertEqual(deck.colors, ["R", "G"]) // red pays for it
        XCTAssertFalse(deck.allows(card("Plateau", cost: "", identity: ["R", "W"], type: "Land")))
        XCTAssertTrue(deck.allows(card("Taiga", cost: "", identity: ["R", "G"], type: "Land")))
        XCTAssertEqual(card("Prison", cost: "{G/P}{2/W}").castingColors, [])
    }

    func testOnlyOwnedCards() {
        var deck = Deck(name: "Owned", format: .standard)
        let elf = card("Elf")
        deck.add(elf, copies: 2)
        XCTAssertFalse(deck.canAdd(elf, owned: 2))
        XCTAssertTrue(deck.canAdd(elf, owned: 3))
        deck.usesOnlyOwnedCards = false
        XCTAssertTrue(deck.canAdd(elf, owned: 0))
        deck.add(elf, copies: 2)
        XCTAssertFalse(deck.canAdd(elf, owned: 9)) // four at most
    }

    func testRoles() {
        func roles(_ text: String, type: String = "Sorcery") -> Set<CardRole> { CardProfile(card("Test", type: type, text: text)).roles }
        XCTAssertEqual(roles("Search your library for a basic land card, put it onto the battlefield tapped, then shuffle."), [.ramp])
        XCTAssertEqual(roles("Draw two cards."), [.draw])
        XCTAssertEqual(roles("Destroy target creature."), [.removal])
        XCTAssertEqual(roles("Destroy all creatures."), [.boardWipe])
        XCTAssertEqual(roles("This spell costs {1} less to cast if it's your turn. Flying"), [])
        XCTAssertEqual(roles("Trample (This creature can deal damage to target player.)", type: "Creature — Elf"), [])
        XCTAssertEqual(roles("{T}: Add {G}.", type: "Land"), [])
    }

    func testSuggestionsFillGaps() {
        var deck = Deck(name: "Helper", format: .commander)
        deck.lead(with: card("Boss", type: "Legendary Creature — Elf", mv: 3, text: "Other Elves you control get +1/+1."))
        var mine = (0..<30).map { card("Bear \($0)", type: "Creature — Bear", mv: Double($0 % 6 + 1)) }
        mine += (0..<30).map { card("Elf \($0)", type: "Creature — Elf", mv: Double($0 % 6 + 1)) }
        mine += (0..<12).map { card("Draw \($0)", type: "Sorcery", mv: Double($0 % 4 + 1), text: "Draw two cards.") }
        mine += (0..<12).map { card("Kill \($0)", type: "Instant", mv: Double($0 % 4 + 1), text: "Destroy target creature.") }
        mine.append(card("Bolt", cost: "{R}", identity: ["R"], type: "Instant", text: "Destroy target creature."))

        let helper = DeckHelper(deck)
        XCTAssertEqual(helper.suggestions(from: mine, need: .role(.draw)).count, 12)
        let elf = helper.suggestions(from: mine, limit: 99).first { $0.card.name == "Elf 1" }
        XCTAssertEqual(elf?.reasons.first, "Works with Boss: Elf cards")
        XCTAssertFalse(helper.suggestions(from: mine, limit: 99).contains { $0.card.name == "Bolt" })

        let full = helper.filled(from: mine)
        XCTAssertEqual(full.cardCount, 100)
        XCTAssertEqual(full.problems, [])
        let balance = Dictionary(uniqueKeysWithValues: DeckHelper(full).balance.map { ($0.name, $0) })
        for name in ["Lands", "Card draw", "Removal", "Creatures"] { XCTAssertEqual(balance[name]?.status, .good, name) }
        XCTAssertEqual(balance["Extra mana"]?.status, .low) // there are none to pick
        XCTAssertGreaterThan(full.cards.filter { $0.name.hasPrefix("Elf") }.count, full.cards.filter { $0.name.hasPrefix("Bear") }.count)
    }

    func testFillingA60CardDeck() {
        var deck = Deck(name: "Sixty", format: .standard)
        deck.chosenColors = ["G"]
        let mine = (0..<20).map { card("Elf \($0)", 3, mv: Double($0 % 5 + 1)) }
        let full = DeckHelper(deck).filled(from: mine)
        XCTAssertEqual(full.cardCount, 60)
        XCTAssertTrue(full.cards.allSatisfy { $0.quantity <= 3 })
        // Copies already in the deck count towards those owned.
        deck.add(mine[0], copies: 2)
        XCTAssertEqual(DeckHelper(deck).filled(from: Array(mine.prefix(1))).quantity(of: "Elf 0"), 3)
        deck.add(mine[0])
        XCTAssertEqual(DeckHelper(deck).suggestions(from: Array(mine.prefix(1))).count, 0)
        XCTAssertEqual(DeckHelper.colorOptions(for: .standard, in: mine).first?.cards, 60)
    }

    func testPrerelease() {
        var library = Library()
        let id = library.addDeck(Deck(name: "Friday", format: .prerelease))
        library.addPool(for: id)
        library.addPool(for: id) // it already has one
        XCTAssertEqual(library.locations.map(\.name), ["Friday cards"])
        library.add(CollectionEntry(card: makeCard("Elf"), quantity: 9)) // not opened at the event
        library.add(CollectionEntry(card: makeCard("Elf"), quantity: 5, locationID: library.locations[0].id))
        library.updateDeck(id) { $0.add(card("Elf"), copies: 5) }
        let deck = library.deck(id)!
        XCTAssertEqual(library.cards(for: deck).cardCount, 5)
        // Any deck can use a binder. A card kept elsewhere still counts as owned.
        var casual = Deck(name: "Casual", format: .casual, cards: [card("Bear")])
        XCTAssertEqual(library.cards(for: casual).cardCount, 14)
        casual.poolIDs = deck.poolIDs
        XCTAssertEqual(library.cards(for: casual).cardCount, 5)
        let trades = library.addLocation(name: "Trades", kind: .binder)
        library.add(CollectionEntry(card: makeCard("Opt"), quantity: 2, locationID: trades))
        casual.poolIDs?.insert(trades)
        XCTAssertEqual(library.cards(for: casual).cardCount, 7)
        XCTAssertEqual(library.pools(for: casual).map(\.name), ["Friday cards", "Trades"])
        casual.poolIDs = []
        XCTAssertEqual(library.cards(for: casual).cardCount, 16)
        library.add(CollectionEntry(card: makeCard("Bear")))
        XCTAssertEqual(library.availability(for: casual)["Bear"], Availability(owned: 1, missing: 0))
        XCTAssertFalse(deck.canAdd(card("Elf"), owned: 5))
        XCTAssertEqual(deck.problems, []) // any number of copies
        XCTAssertEqual(deck.landCount, 17)
        XCTAssertEqual(deck.missingCards, 18)

        // Black and green have the most cards, but white and blue have the better ones.
        var pool = (0..<15).map { card("Good \($0)", cost: $0 % 2 == 0 ? "{1}{W}" : "{1}{U}", identity: [], mv: Double($0 % 4 + 1), text: "Flying") }
        pool += (0..<10).map { card("Kill \($0)", cost: "{W}", identity: ["W"], type: "Instant", mv: Double($0 % 3 + 2), text: "Destroy target creature.") }
        pool += (0..<30).map { card("Dull \($0)", cost: $0 % 2 == 0 ? "{1}{B}" : "{1}{G}", identity: [], mv: Double($0 % 5 + 1)) }
        let best = DeckHelper.colorOptions(for: .prerelease, in: pool)[0]
        XCTAssertEqual(best.colors, [.white, .blue])
        XCTAssertEqual([best.cards, best.creatures, best.removal], [25, 15, 10])
        var friday = Deck(name: "Friday", format: .prerelease)
        friday.chosenColors = ["W", "U"]
        let full = DeckHelper(friday).filled(from: pool)
        XCTAssertEqual(full.cardCount, 40)
        XCTAssertEqual(full.landCount, 17)
        // Nothing changes for a deck whose binder was deleted.
        library.deleteLocation(library.locations[0].id)
        XCTAssertEqual(library.cards(for: deck).cardCount, 17)
    }

    func testBuildingAroundACard() {
        var deck = Deck(name: "Around", format: .casual)
        let lord = card("Elf Lord", 3, mv: 2, text: "Other Elves you control get +1/+1.")
        deck.add(lord)
        var mine = [lord] + (0..<9).map { card("Aaa Bear \($0)", 4, type: "Creature — Bear", mv: 3) }
        mine += (0..<9).map { card("Elf \($0)", 4, mv: 3) }
        XCTAssertFalse(deck.isFocus("Elf Lord"))
        deck.focusNames = ["Elf Lord"]
        let suggestions = DeckHelper(deck).suggestions(from: mine)
        XCTAssertEqual(suggestions[0].reasons.first, "You're building the deck around it") // more copies
        XCTAssertEqual(suggestions[1].reasons.first, "Works with Elf Lord: Elf cards")
        XCTAssertEqual(DeckHelper.interests(of: lord, known: mine), ["Elf cards"])
        let full = DeckHelper(deck).filled(from: mine)
        XCTAssertEqual(full.cardCount, 60)
        XCTAssertEqual(full.quantity(of: "Elf Lord"), 3)
        XCTAssertGreaterThan(full.cards.filter { $0.name.hasPrefix("Elf ") }.count, full.cards.filter { $0.name.hasPrefix("Aaa") }.count)
        deck.setQuantity(0, of: "Elf Lord")
        XCTAssertEqual(deck.focusNames, [])
    }

    func testCardsThatOnlyLookUseful() {
        func roles(_ text: String) -> Set<CardRole> { CardProfile(card("Test", type: "Instant", text: text)).roles }
        XCTAssertEqual(roles("Whenever you draw your second card each turn, put a +1/+1 counter on this creature."), [])
        XCTAssertEqual(roles("Whenever you draw a card, you gain 1 life."), [])
        XCTAssertEqual(roles("You draw two cards and lose 2 life."), [.draw])
        XCTAssertEqual(roles("Whenever you draw a card, you gain 1 life.\nWhen this enters, you draw a card."), [.draw])
        XCTAssertEqual(roles("Target creature gets -4/-0 until end of turn."), [])
        XCTAssertEqual(roles("Target creature gets -0/-3 until end of turn."), [.removal])
        XCTAssertEqual(roles("Enchanted creature gets -3/-0."), [])
        XCTAssertEqual(roles("Creatures your opponents control get -2/-0 until end of turn."), [])
        XCTAssertEqual(roles("Creatures your opponents control get -2/-2 until end of turn."), [.boardWipe])
        XCTAssertEqual(roles("Exile target instant, or sorcery card with lesser mana value from an opponent's graveyard."), [])
        XCTAssertEqual(roles("Destroy target creature, then draw a card."), [.removal, .draw])
        XCTAssertEqual(roles("Test deals damage equal to the number of creatures you control plus the number of Equipment you control to target creature."), [.removal])
        XCTAssertEqual(roles("Whenever this creature deals combat damage to a player, you may return up to one target creature card to your hand."), [])
    }

    func testProtection() {
        func protects(_ text: String, type: String = "Instant") -> Bool { CardProfile(card("Test", type: type, text: text)).roles.contains(.protection) }
        for text in ["Target creature you control gains hexproof and indestructible until end of turn.", "Equipped creature has haste and shroud.\nEquip {0}",
                     "Creatures you control gain indestructible until end of turn.", "Any number of target nonland permanents you control phase out.",
                     "Target creature gets +1/+1 until end of turn. It gains protection from the color of your choice until end of turn.",
                     "Regenerate target creature.", "Exile target creature you control, then return that card to the battlefield under your control.",
                     "Until end of turn, target creature gains \"When this creature dies, return it to the battlefield tapped under its owner's control.\""] {
            XCTAssertTrue(protects(text), text)
        }
        for text in ["Hexproof", "Indestructible", "{1}: Test gains indestructible until end of turn.", "Sacrifice another creature: Test gains indestructible until end of turn.",
                     "Destroy target creature.", "Target creature loses hexproof until end of turn.", "Exile target creature. Its controller gains 3 life."] {
            XCTAssertFalse(protects(text, type: "Creature — Elf"), text)
        }
        // Commander decks need some, and other decks don't have to.
        XCTAssertTrue(DeckHelper(Deck(name: "", format: .commander)).balance.contains { $0.role == .protection })
        XCTAssertFalse(DeckHelper(Deck(name: "", format: .standard)).balance.contains { $0.role == .protection })
    }

    func testSwaps() {
        let mine = (0..<6).map { card("Elf \($0)", 4, mv: Double(1 + $0 / 2), text: "Whenever another Elf enters, you gain 1 life.") }
            + (0..<2).map { card("Draw \($0)", 4, type: "Sorcery", mv: 4, text: "Draw two cards.") }
            + [card("Weak", 4, type: "Enchantment", mv: 6, text: "Whenever an artifact you control enters, scry 1."),
               card("Kill", 2, type: "Instant", mv: 2, text: "Destroy target creature.")]
        var deck = Deck(name: "Elves", format: .standard)
        mine.prefix(8).forEach { deck.add($0, copies: 4) }
        deck.add(mine[8], copies: 4)

        var swaps = DeckHelper(deck).swaps(from: mine)
        XCTAssertEqual(swaps.first?.out.name, "Weak")
        XCTAssertEqual(swaps.first?.outReason, "Works best with artifacts, and the deck has none")
        XCTAssertEqual(swaps.first?.isOwned, true)
        let kill = card("Kill", 4, type: "Instant", mv: 2, text: "Destroy target creature.")
        XCTAssertEqual(DeckHelper(deck).swaps(from: [], toBuy: [kill]).first?.isOwned, false)

        // Only as many copies as the user has.
        let few = DeckHelper(deck).swaps(from: [mine[9]])
        XCTAssertEqual(few.first?.copies, 2)
        XCTAssertEqual(few.first?.reasons.first, "Removal: you have 0 of about 6")
        let count = deck.cardCount
        var changed = deck
        changed.apply(few[0])
        XCTAssertEqual([changed.quantity(of: "Weak"), changed.quantity(of: "Kill"), changed.cardCount], [2, 2, count])
        changed.setQuantity(1, of: "Weak")
        let before = changed
        changed.apply(few[0]) // out of date
        XCTAssertEqual(changed, before)

        // Cards the user keeps or builds around stay.
        deck.keptNames = ["Weak"]
        swaps = DeckHelper(deck).swaps(from: mine)
        XCTAssertFalse(swaps.contains { $0.out.name == "Weak" })
        deck.keptNames = nil
        deck.focusNames = ["Weak"]
        XCTAssertFalse(DeckHelper(deck).swaps(from: mine).contains { $0.out.name == "Weak" })
        XCTAssertEqual(DeckHelper(deck).swaps(from: []).count, 0)
    }

    func testSwapsKeepTheLastCardForAJob() {
        var deck = Deck(name: "One answer", format: .standard)
        for index in 0..<8 { deck.add(card("Elf \(index)"), copies: 4) }
        deck.add(card("Kill", type: "Sorcery", mv: 7, text: "Destroy target creature."), copies: 4)
        let extra = card("Elf King", 4, cost: "{G}", mv: 1, text: "Other Elf creatures you control get +1/+1.")
        XCTAssertFalse(DeckHelper(deck).swaps(from: [extra]).contains { $0.out.name == "Kill" })
    }

    /// 100 cards: a commander, and enough of everything except cards that stop flyers.
    private func fullCommanderDeck() -> Deck {
        var deck = Deck(name: "Full", format: .commander)
        deck.add(card("Boss", type: "Legendary Creature — Elf", mv: 4))
        deck.commanderName = "Boss"
        for index in 0..<24 { deck.add(card("Elf \(index)", mv: Double(1 + index % 5))) }
        for index in 0..<10 { deck.add(card("Mana \(index)", type: "Artifact", mv: 2, text: "{T}: Add {G}.")) }
        for index in 0..<10 { deck.add(card("Draw \(index)", type: "Sorcery", mv: 4, text: "Draw two cards.")) }
        for index in 0..<10 { deck.add(card("Kill \(index)", type: "Instant", mv: 2, text: "Counter target spell.")) }
        for index in 0..<8 { deck.add(card("Odd \(index)", type: "Enchantment", mv: 3, text: "Whenever an artifact you control enters, scry 1.")) }
        return deck
    }

    func testReplacingACardInAFullDeck() {
        var deck = fullCommanderDeck()
        XCTAssertEqual([deck.cardCount, deck.missingCards], [100, 0])
        let spider = card("Spider", mv: 3, text: "Reach")
        let options = DeckHelper(deck).replacements(for: spider, isOwned: true)
        XCTAssertEqual(options.count, 5)
        XCTAssertTrue(options.allSatisfy { ["Odd", "Elf"].contains(String($0.out.name.prefix(3))) && $0.copies == 1 && $0.isOwned }, "\(options.map(\.out.name))")
        XCTAssertTrue(options[0].reasons.contains("Helps against flying creatures, where you're weak"), "\(options[0].reasons)")

        // The number of cards and lands stays the same.
        let lands = deck.landCount
        deck.apply(options[0])
        XCTAssertEqual([deck.cardCount, deck.landCount, deck.quantity(of: "Spider")], [100, lands, 1])

        // The commander and kept cards aren't offered, nor the last cards for a job.
        deck.keptNames = Set((0..<8).map { "Odd \($0)" })
        let others = DeckHelper(deck).replacements(for: spider, isOwned: true, limit: 100).map(\.out.name)
        XCTAssertFalse(others.isEmpty)
        XCTAssertTrue(others.allSatisfy { $0.hasPrefix("Elf") || $0.hasPrefix("Spider") }, "\(others)")
    }

    func testLandToSpare() {
        var deck = fullCommanderDeck()
        let needed = deck.recommendedLands
        deck.chosenBasics = ["Forest": needed]
        XCTAssertFalse(deck.hasLandToSpare)
        deck.chosenBasics = ["Forest": needed + 2, "Wastes": 1]
        XCTAssertTrue(deck.hasLandToSpare)
        let count = deck.cardCount
        deck.addReplacingBasicLand(card("Spider", mv: 3))
        XCTAssertEqual(lands(deck), ["Forest": needed + 1, "Wastes": 1])
        XCTAssertEqual(deck.cardCount, count)
    }

    func testSwapsLookAtWeakMatchupsAndListGaps() {
        let deck = fullCommanderDeck()
        let plain = card("Bear", mv: 3), spider = card("Spider", mv: 3, text: "Reach")
        // Between two similar cards, the one that helps where the deck is weak wins.
        XCTAssertEqual(DeckHelper(deck).swaps(from: [plain, spider], limit: 1).first?.card.name, "Spider")
        XCTAssertTrue(DeckHelper(deck).matchups.contains { $0.threat == .flying && $0.status == .weak })

        // A weak matchup is enough reason by itself.
        var fine = deck
        for index in 0..<8 {
            fine.setQuantity(0, of: "Odd \(index)")
            fine.add(card("Bear \(index)", mv: 3))
        }
        fine.keptNames = Set(fine.cards.map(\.name).filter { !$0.hasPrefix("Bear") })
        XCTAssertEqual(DeckHelper(fine).swaps(from: [spider]).first?.card.name, "Spider")

        let gaps = DeckHelper(deck).gaps(after: [], cards: [spider]).map(\.need)
        XCTAssertTrue(gaps.contains(.against(.flying)))
        XCTAssertTrue(gaps.contains(.role(.boardWipe)))
        XCTAssertFalse(gaps.contains(.role(.draw))) // there's enough
        let swaps = DeckHelper(deck).swaps(from: [spider])
        XCTAssertFalse(DeckHelper(deck).gaps(after: swaps, cards: [spider]).contains { $0.need == .against(.flying) })
        XCTAssertEqual(CardNeed.against(.flying).label, "Against flying creatures")
    }

    /// A full deck used to be left weak against something that the user had cards for, and no swaps were offered.
    func testFillingAndSwappingAgree() {
        var mine = (0..<30).map { card("Elf \($0)", mv: Double(1 + $0 % 5), text: $0 % 3 == 0 ? "Whenever another Elf enters, you gain 1 life." : "") }
        mine += (0..<12).map { card("Mana \($0)", type: "Artifact", mv: 2, text: "{T}: Add {G}.") }
        mine += (0..<12).map { card("Draw \($0)", type: "Sorcery", mv: Double(2 + $0 % 3), text: "Draw two cards.") }
        mine += (0..<12).map { card("Shock \($0)", type: "Instant", mv: Double(1 + $0 % 3), text: "This spell deals 2 damage to target creature.") }
        mine += (0..<8).map { card("Spider \($0)", mv: 6, text: "Reach") }
        mine += (0..<5).map { card("Break \($0)", type: "Instant", mv: 5, text: "Destroy target artifact.") }
        mine += (0..<6).map { card("Doom \($0)", type: "Sorcery", mv: 5, text: "Destroy target creature.") }
        mine += [card("Red", cost: "{R}", identity: ["R"]), card("Banned", legal: ["standard"])]
        for index in 0..<4 { mine[index].quantity = 5 } // more copies than are allowed
        let boss = card("Boss", type: "Legendary Creature — Elf", mv: 4)
        var deck = Deck(name: "Full", format: .commander)
        deck.lead(with: boss)
        deck.add(mine[4])
        deck.keptNames = [mine[4].name]

        let full = DeckHelper(deck).filled(from: mine)
        XCTAssertEqual([full.cardCount, full.missingCards], [100, 0])
        XCTAssertEqual(full.problems.filter(\.isBroken), [])
        XCTAssertTrue(full.cards.allSatisfy { $0.quantity == 1 })
        XCTAssertEqual([full.quantity(of: "Boss"), full.quantity(of: "Elf 4"), full.quantity(of: "Red"), full.quantity(of: "Banned")], [1, 1, 0, 0])
        XCTAssertEqual(DeckHelper(full).matchups.filter { $0.status == .weak }.map { "\($0)" }, [])
        XCTAssertEqual(DeckHelper(full).swaps(from: mine).map(\.id), [])

        // A deck without the answers gets them, one swap at a time, and stays a legal deck of 100 cards.
        var poor = deck
        for item in mine where poor.cards.count < 63 && !["Doom", "Brea", "Spid"].contains(String(item.name.prefix(4))) && poor.allows(item) {
            if poor.quantity(of: item.name) == 0 { poor.add(item) }
        }
        let size = poor.cardCount
        XCTAssertTrue(DeckHelper(poor).matchups.contains { $0.threat == .artifacts && $0.status == .weak })
        var steps = 0
        while let swap = DeckHelper(poor).swaps(from: mine, limit: 1).first, steps < 60 {
            poor.apply(swap)
            steps += 1
            XCTAssertEqual(poor.cardCount, size)
        }
        XCTAssertTrue((1..<60).contains(steps), "\(steps)")
        XCTAssertEqual(poor.problems.filter(\.isBroken), [])
        XCTAssertFalse(DeckHelper(poor).matchups.contains { $0.threat == .artifacts && $0.status == .weak })
    }

    func testClosedSectionsAndOrder() throws {
        var deck = Deck(name: "Test", format: .commander)
        deck.add(card("Spell", type: "Instant"))
        deck.add(card("Zed", mv: 1))
        deck.add(card("Boss", type: "Legendary Creature — Elf", mv: 5))
        deck.add(card("Abe", mv: 3))
        deck.commanderName = "Boss"
        XCTAssertEqual(deck.namesInOrder, ["Boss", "Zed", "Abe", "Spell"])
        deck.setClosed(true, ["Creatures", "Instants and sorceries"])
        deck.setClosed(false, ["Instants and sorceries"])
        let saved = try JSONDecoder().decode(Deck.self, from: JSONEncoder().encode(deck))
        XCTAssertTrue(saved.isClosed("Creatures"))
        XCTAssertFalse(saved.isClosed("Instants and sorceries"))

        deck.poolIDs = [UUID()]
        deck.keptNames = ["Abe"]
        let pools = deck.poolIDs
        deck.clear()
        XCTAssertEqual(deck.cards, [])
        XCTAssertNil(deck.commanderName)
        XCTAssertNil(deck.keptNames)
        XCTAssertEqual(deck.name, "Test")
        XCTAssertEqual(deck.format, .commander)
        XCTAssertEqual(deck.poolIDs, pools)
    }

    func testBoardWipes() {
        func isWipe(_ text: String) -> Bool { CardProfile(card("Test", type: "Sorcery", text: text)).roles.contains(.boardWipe) }
        for text in ["Destroy all creatures.", "Destroy all non-Dragon creatures.", "Destroy each nonland permanent with mana value 2 or less.",
                     "When this creature enters, if you cast it from your hand, return all permanents to their owners' hands except for Giants, Wizards, and lands.",
                     "Return each creature your opponents control with toughness 3 or less to its owner's hand.",
                     "Test deals 2 damage to each opponent and each creature they control.", "Put X -1/-1 counters on each creature.",
                     "Each non-Vampire creature gets -2/-2 until end of turn.", "Each player chooses a creature they control, then sacrifices the rest.",
                     "Destroy target creature.\nOverload {2}{W}{W}"] {
            XCTAssertTrue(isWipe(text), text)
        }
        for text in ["Destroy target creature.", "Exile all creature cards from all graveyards.", "Exile each creature you control. Return those cards to the battlefield.",
                     "Put a +1/+1 counter on each creature you control.", "Return all creature cards from your graveyard to your hand.",
                     "Test deals 2 damage to each opponent.", "Each creature you control gets +1/+1."] {
            XCTAssertFalse(isWipe(text), text)
        }
    }

    func testMatchups() {
        func answers(_ text: String, type: String = "Instant") -> Set<Answer> { CardProfile(card("Test", type: type, text: text)).answers }
        XCTAssertEqual(answers("Reach", type: "Creature — Spider"), [.blocksFlyers])
        XCTAssertEqual(answers("Target creature gains flying.\nFlying"), [])
        XCTAssertEqual(answers("Destroy target creature."), [.creatures, .anySize])
        XCTAssertEqual(answers("Destroy target creature with power 3 or less."), [.creatures])
        XCTAssertEqual(answers("Test deals 3 damage to any target."), [.creatures])
        XCTAssertEqual(answers("Destroy target artifact or enchantment."), [.artifacts])
        XCTAssertEqual(answers("Exile target nonland permanent."), [.creatures, .anySize, .artifacts])
        XCTAssertEqual(answers("Exile target creature card from a graveyard."), [])
        XCTAssertEqual(answers("Exile target enchantment, instant, or sorcery card with lesser mana value from a graveyard."), [])
        XCTAssertEqual(answers("Return target creature card from your graveyard to your hand."), [.comesBack])

        var deck = Deck(name: "Match", format: .standard)
        for index in 0..<4 { deck.add(card("Spider \(index)", type: "Creature — Spider", mv: 2, text: "Reach"), copies: 4) }
        deck.add(card("Wrath", type: "Sorcery", mv: 4, text: "Destroy all creatures."), copies: 2)
        let matchups = Dictionary(uniqueKeysWithValues: DeckHelper(deck).matchups.map { ($0.threat, $0) })
        XCTAssertEqual(matchups[.flying]?.status, .strong)
        XCTAssertEqual(matchups[.flying]?.detail, "16 can block flyers, 2 can remove one")
        XCTAssertEqual(matchups[.swarm]?.detail, "16 cheap blockers, 2 board wipes")
        XCTAssertEqual(matchups[.artifacts]?.status, .weak)
        XCTAssertEqual(matchups[.artifacts]?.detail, "None of your cards help.")
        let naturalize = card("Naturalize", type: "Instant", text: "Destroy target artifact or enchantment.")
        XCTAssertEqual(DeckHelper(deck).suggestions(from: [naturalize, card("Elf")], need: .against(.artifacts)).map(\.card.name), ["Naturalize"])
    }

    func testDeckFromBinder() {
        var library = Library()
        let id = library.addLocation(name: "Wolves", kind: .binder)
        func keep(_ card: ScryfallCard, _ quantity: Int = 1, foil: Bool = false) {
            library.add(CollectionEntry(card: card, quantity: quantity, finish: foil ? .foil : .nonfoil, locationID: id))
        }
        func scryfall(_ name: String, _ type: String, identity: [String]) -> ScryfallCard {
            var card = makeCard(name, type: type)
            card.legalities = ["standard": "legal", "commander": "legal"]
            card.colorIdentity = identity
            return card
        }
        keep(scryfall("Boss", "Legendary Creature — Wolf", identity: ["B", "G"]))
        keep(scryfall("Helper", "Legendary Creature — Wolf", identity: ["G"])) // can't lead black cards
        keep(scryfall("Knife", "Instant", identity: ["B"]))
        keep(scryfall("Knife", "Instant", identity: ["B"]), foil: true)
        keep(scryfall("Swamp", "Basic Land — Swamp", identity: ["B"]), 30)
        library.add(CollectionEntry(card: makeCard("Elsewhere")))
        let binder = library.location(id)!

        XCTAssertEqual(library.likelyFormat(of: binder), .standard)
        let deck = library.deck(from: binder, format: .commander)
        XCTAssertEqual(deck.name, "Wolves")
        XCTAssertEqual(deck.commanderName, "Boss")
        XCTAssertEqual(deck.cards.map(\.quantity), [1, 1, 2])
        XCTAssertEqual(deck.chosenBasics, ["Swamp": 30])
        XCTAssertEqual(deck.cardCount, 34)
        XCTAssertEqual(library.entries.cardCount, 35)
        XCTAssertNil(library.deck(from: binder, format: .standard).commanderName)
        XCTAssertEqual(library.deck(from: binder, format: .prerelease).poolIDs, [id])
        keep(scryfall("Swamp", "Basic Land — Swamp", identity: ["B"]), 66)
        XCTAssertEqual(library.likelyFormat(of: binder), .commander)
    }

    func testWhereabouts() {
        var library = Library()
        library.add(CollectionEntry(card: makeCard("Opt"), quantity: 2))
        XCTAssertNil(library.whereabouts(of: "Opt"))
        let wolves = library.addLocation(name: "Wolves", kind: .binder), trades = library.addLocation(name: "Trades", kind: .binder)
        library.add(CollectionEntry(card: makeCard("Elf"), quantity: 3, locationID: wolves))
        XCTAssertEqual(library.whereabouts(of: "Elf"), "Wolves")
        library.add(CollectionEntry(card: makeCard("Opt"), quantity: 1, locationID: wolves))
        library.add(CollectionEntry(card: makeCard("Opt", id: "other"), quantity: 4, locationID: trades))
        XCTAssertEqual(library.whereabouts(of: "Opt"), "4 in Trades, 1 in Wolves, 2 loose")
        XCTAssertNil(library.whereabouts(of: "Missing"))
    }

    func testCopyLimits() {
        var deck = Deck(name: "Limits", format: .standard)
        deck.add(card("Rats", 1, text: "A deck can have any number of cards named Rats."), copies: 20)
        deck.add(card("Dwarves", 1, text: "A deck can have up to seven cards named Dwarves."), copies: 8)
        deck.add(card("Elf"), copies: 4)
        XCTAssertEqual(deck.problems.filter(\.isBroken).map(\.text), ["Too many copies: Dwarves."])
    }

    func testAvailability() {
        var library = Library()
        for (name, quantity) in [("Opt", 1), ("Elf", 4), ("Bear", 1)] {
            library.add(CollectionEntry(card: makeCard(name), quantity: quantity))
        }
        let first = library.addDeck(Deck(name: "First", format: .casual, cards: [card("Opt"), card("Elf", 2), card("Bear", 3), card("Ring", usd: "2")]))
        library.addDeck(Deck(name: "First", format: .casual, cards: [card("Opt"), card("Elf", 2)]))
        XCTAssertEqual(library.decks.map(\.name), ["First", "First 2"])
        let deck = library.deck(first)!
        XCTAssertEqual(library.availability(for: deck), [
            "Opt": Availability(owned: 1, missing: 0),
            "Elf": Availability(owned: 4, missing: 0),
            "Bear": Availability(owned: 1, missing: 2),
            "Ring": Availability(owned: 0, missing: 1),
        ])
        XCTAssertEqual(library.shoppingText(for: deck), "2 Bear\n1 Ring\n24 Forest\n")
        XCTAssertEqual(deck.cards.last?.price(in: .usd), 2)
    }

    func testListCanBeReadAgain() throws {
        var deck = Deck(name: "List", format: .commander, cards: [card("Elf"), card("Smaug // Spew Flame", type: "Creature // Sorcery")])
        deck.lead(with: card("Leader", type: "Legendary Creature — Elf"))
        XCTAssertEqual(deck.listText, "Commander\n1 Leader\n\nDeck\n1 Elf\n1 Smaug // Spew Flame\n37 Forest\n")
        let rows = try CollectionImporter.parse(Data(deck.listText.utf8)).rows
        XCTAssertEqual(rows.map(\.name), ["Leader", "Elf", "Smaug // Spew Flame", "Forest"])
    }

    func testOldDecksBecomeLists() throws {
        // A file from version 1.7, which has no deck lists.
        var old = Library()
        let place = old.addLocation(name: "Burn", kind: .deck)
        let binder = old.addLocation(name: "Trades", kind: .binder)
        old.add(CollectionEntry(card: makeCard("Bolt"), quantity: 3, locationID: place))
        old.add(CollectionEntry(card: makeCard("Mountain", type: "Basic Land — Mountain"), quantity: 20, locationID: place))
        old.add(CollectionEntry(card: makeCard("Opt"), locationID: binder))
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(old)) as! [String: Any]
        json["decks"] = nil
        var library = try XCTUnwrap(CollectionFile.backup(from: JSONSerialization.data(withJSONObject: json)))
        library.convertDeckLocations()
        XCTAssertEqual(library.locations.map(\.name), ["Trades"])
        XCTAssertEqual(library.entries.cardCount, 24)
        XCTAssertEqual(library.decks.map(\.name), ["Burn"])
        XCTAssertEqual(library.decks[0].cards.map(\.quantity), [3])
        XCTAssertEqual(library.decks[0].chosenBasics, ["Mountain": 20])
        XCTAssertEqual(CollectionFile.backup(from: Data(CollectionExporter.backup(library).utf8)), library)
        XCTAssertNil(CollectionFile.backup(from: Data("Quantity,Name\n1,Opt".utf8)))
    }

    func testSearchLimits() {
        var deck = Deck(name: "Search", format: .commander)
        XCTAssertEqual(ScryfallClient.limits(for: deck), ["legal:commander"])
        deck.lead(with: card("Leader", identity: ["B", "G"], type: "Legendary Creature — Elf"))
        XCTAssertEqual(ScryfallClient.limits(for: deck), ["legal:commander", "id<=bg"])
        XCTAssertEqual(ScryfallClient.limits(for: nil), [])
    }

    func testFactsArriveWithPrices() {
        var library = Library(entries: [CollectionEntry(card: makeCard("Opt"))])
        library.addDeck(Deck(name: "Deck", format: .standard, cards: [DeckCard(makeCard("Opt"))]))
        XCTAssertNil(library.entries[0].facts)
        XCTAssertTrue(library.decks[0].problems.contains { $0.text.contains("haven't been checked") })
        var fresh = makeCard("Opt")
        fresh.legalities = ["standard": "legal", "modern": "legal", "commander": "banned"]
        library.updatePrices(from: [fresh])
        XCTAssertEqual(library.entries[0].facts?.legalIn, ["standard"])
        XCTAssertEqual(library.decks[0].cards[0].facts?.legalIn, ["standard"])
    }
}
