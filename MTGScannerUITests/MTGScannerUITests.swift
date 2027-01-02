import XCTest

final class MTGScannerUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = false
    }

    override func record(_ issue: XCTIssue) {
        screenshot("Failure")
        super.record(issue)
    }

    private func launch(importing text: String? = nil, cameraShowing card: String? = nil, withFullDeck: Bool = false,
                        withChecklist: Bool = false, largeText: Bool = false) {
        app.launchArguments = ["-sampleData"] + (largeText ? ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXXL"] : [])
        app.launchEnvironment["CHECKLIST"] = withChecklist ? "1" : nil
        app.launchEnvironment["IMPORT_TEXT"] = text
        app.launchEnvironment["SAMPLE_CARD"] = card
        app.launchEnvironment["FULL_DECK"] = withFullDeck ? "1" : nil
        app.launch()
    }

    private func screenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func tap(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 10), "\(element) is missing", file: file, line: line)
        element.tap()
    }

    /// List rows are read out as one element that starts with the card's name.
    private func text(containing part: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", part)).firstMatch
    }

    /// Unlike `isHittable` and `frame`, doesn't fail the test if the element disappears while it's being checked.
    private func isOnScreen(_ element: XCUIElement) -> Bool {
        guard let frame = try? element.snapshot().frame else { return false }
        return !frame.isEmpty && app.frame.contains(frame)
    }

    func testMovingCardsBetweenBinders() {
        launch()
        XCTAssertTrue(text(containing: "7 cards").waitForExistence(timeout: 10))
        screenshot("1 Collection")

        tap(app.buttons["More"])
        screenshot("2 Menu")
        tap(app.buttons["Select cards"])
        tap(text(containing: "Llanowar Elves"))
        XCTAssertTrue(text(containing: "1 selected").waitForExistence(timeout: 5))
        screenshot("3 Selecting")
        tap(app.buttons["Move…"])
        tap(app.buttons["New binder…"])
        let name = app.textFields["Name"]
        tap(name)
        name.typeText("Elves")
        tap(app.buttons["Save"])
        XCTAssertTrue(app.buttons["Save"].waitForNonExistence(timeout: 5))

        // Cards still open from the main list after select mode.
        tap(text(containing: "Opt, "))
        XCTAssertTrue(text(containing: "Quantity: ").waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()

        tap(app.tabBars.buttons["Binders & Decks"])
        XCTAssertTrue(text(containing: "4 cards").waitForExistence(timeout: 5))
        screenshot("4 Binders and decks")
        tap(text(containing: "4 cards"))
        tap(text(containing: "Llanowar Elves"))

        // Move one of the four copies to the binder.
        let place = text(containing: "Kept in")
        XCTAssertTrue(text(containing: "Quantity: ").waitForExistence(timeout: 5))
        for _ in 0..<5 where !(place.exists && place.isHittable) { app.swipeUp() }
        screenshot("5 Card")
        place.tap()
        // The card's own quantity stepper is still there, behind the sheet.
        let stepper = app.steppers.matching(NSPredicate(format: "label CONTAINS 'Copies to move'")).firstMatch
        for _ in 0..<3 { tap(stepper.buttons.element(boundBy: 0)) }
        XCTAssertTrue(text(containing: "Copies to move: 1 of 4").waitForExistence(timeout: 5))
        screenshot("6 Move")
        tap(app.buttons["Trade binder"])
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(text(containing: "3 cards").waitForExistence(timeout: 5))
        screenshot("7 Deck")
        tap(app.tabBars.buttons["Collection"])
        XCTAssertTrue(text(containing: "Kept in Elves").waitForExistence(timeout: 5))
        screenshot("50 Binder names")
    }

    func testAbout() {
        launch()
        tap(app.buttons["More"])
        tap(app.buttons["About this app"])
        XCTAssertTrue(text(containing: "Version").waitForExistence(timeout: 5))
        screenshot("14 About")
        app.swipeUp()
        screenshot("15 About, further down")
    }

    /// Looks cards up on Scryfall, so it needs a network connection.
    func testChangingFinishCombinesCards() {
        launch(importing: "1 Lightning Bolt (M10) 146\n1 Lightning Bolt (M10) 146 *F*")
        tap(app.buttons["More"])
        tap(app.buttons["Import…"])
        let add = app.buttons["Add 2 cards"]
        XCTAssertTrue(add.waitForExistence(timeout: 30))
        add.tap()
        tap(text(containing: "Near Mint · Foil"))
        XCTAssertTrue(text(containing: "of 5").waitForExistence(timeout: 5))
        tap(text(containing: "Finish"))
        tap(app.buttons["Regular"])
        XCTAssertTrue(text(containing: "Quantity: 2").waitForExistence(timeout: 5))
        XCTAssertTrue(text(containing: "of 4").exists)
        screenshot("16 Combined")
        app.swipeLeft()
        app.swipeLeft()
        XCTAssertFalse(text(containing: "no longer in your collection").exists)
    }

    func testChangingJustOneCopy() {
        launch()
        tap(text(containing: "Llanowar Elves"))
        for _ in 0..<5 where !app.buttons["Change just some copies…"].isHittable { app.swipeUp() }
        tap(app.buttons["Change just some copies…"])
        XCTAssertTrue(text(containing: "Copies to change: 1 of 4").waitForExistence(timeout: 5))
        tap(text(containing: "New finish"))
        tap(app.buttons["Foil"])
        screenshot("17 Change some")
        tap(app.navigationBars.buttons["Change"])
        app.navigationBars.buttons["Collection"].tap()
        XCTAssertTrue(text(containing: "Near Mint · Foil").waitForExistence(timeout: 5))
        XCTAssertTrue(text(containing: "×3").exists)
        XCTAssertTrue(text(containing: "7 cards").exists)
        screenshot("18 Changed one")
    }

    /// Needs a network connection.
    func testAddingBySetAndNumber() {
        launch()
        tap(app.buttons["Add by name"])
        let field = app.searchFields["Card name, or set and number"]
        tap(field)
        field.typeText("HOB 247")
        let row = text(containing: "Number 247")
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        screenshot("19 Set and number")
        row.tap()
        XCTAssertTrue(text(containing: "The Arkenstone").waitForExistence(timeout: 5))
        XCTAssertTrue(text(containing: "8 cards").exists)
    }

    /// Needs a network connection.
    func testScanningCardWithoutItsNameOnTop() {
        launch(cameraShowing: "https://api.scryfall.com/cards/hob/247?format=image&version=large")
        tap(app.tabBars.buttons["Scan"])
        XCTAssertTrue(text(containing: "You have 1").waitForExistence(timeout: 60))
        XCTAssertTrue(text(containing: "The Hobbit #247").exists)
        screenshot("20 Scanned by number")
    }

    /// Needs a network connection for the card that isn't owned.
    func testBuildingADeck() throws {
        launch()
        tap(app.tabBars.buttons["Binders & Decks"])
        tap(app.buttons["New deck"])
        let name = app.textFields["Deck name"]
        tap(name)
        name.typeText("Elf party")
        tap(app.buttons["Standard"])
        tap(app.buttons["Create"])
        XCTAssertTrue(text(containing: "0 of 60 cards").waitForExistence(timeout: 5))

        app.swipeUp()
        tap(app.buttons["Add creatures"])
        let elves = app.buttons["Add Llanowar Elves"]
        XCTAssertTrue(elves.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Add Opt"].exists) // not a creature
        screenshot("27 Adding creatures")
        for _ in 0..<4 { elves.tap() }
        XCTAssertFalse(elves.isEnabled) // all four are in the deck
        tap(app.buttons["Done"])

        // Green is now the deck's color, so blue cards are left out until blue is chosen.
        for _ in 0..<4 where !app.buttons["Add any cards"].isHittable { app.swipeUp() }
        tap(app.buttons["Add any cards"])
        XCTAssertTrue(elves.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Add Opt"].exists)
        // The deck behind the sheet has the same dots.
        app.buttons.matching(identifier: "Blue").allElementsBoundByIndex.last { $0.isHittable }?.tap()
        tap(app.buttons["Add Opt"])
        XCTAssertFalse(app.buttons["Add Shivan Fire"].exists) // not allowed in Standard
        screenshot("28 Any cards")
        app.switches["Only cards I own"].switches.firstMatch.tap()
        let search = app.searchFields["Card name"]
        tap(search)
        search.typeText("Attercop")
        tap(app.buttons["Add Attercop"])
        if app.buttons["Cancel"].exists { app.buttons["Cancel"].tap() }
        tap(app.buttons["Done"])
        // The sheet has the same title as the row below, until it's gone.
        XCTAssertTrue(app.buttons["Done"].waitForNonExistence(timeout: 5))
        for _ in 0..<4 where !isOnScreen(text(containing: "30 of 60 cards")) { app.swipeDown() }
        XCTAssertTrue(text(containing: "Need 1 card").exists)
        screenshot("29 Deck")
        for _ in 0..<4 where !isOnScreen(text(containing: "Llanowar Elves")) { app.swipeUp(velocity: .slow) }

        tap(text(containing: "Llanowar Elves"))
        XCTAssertTrue(app.navigationBars["Llanowar Elves"].waitForExistence(timeout: 5))
        XCTAssertTrue(text(containing: "1 of 3").exists)
        app.swipeLeft()
        XCTAssertTrue(app.navigationBars["Attercop"].waitForExistence(timeout: 5))
        screenshot("51 Swiped in a deck")
        app.swipeRight()
        XCTAssertTrue(app.navigationBars["Llanowar Elves"].waitForExistence(timeout: 5))
        // The cards on either side may be loaded too.
        func around() -> XCUIElement? { app.switches.matching(identifier: "Build around this card").allElementsBoundByIndex.first(where: isOnScreen) }
        for _ in 0..<4 where around() == nil { app.swipeUp() }
        try XCTUnwrap(around()).switches.firstMatch.tap()
        XCTAssertTrue(text(containing: "Suggestions will favor").exists)
        screenshot("45 Build around")
        tap(app.buttons["Done"])
        XCTAssertTrue(app.buttons["Done"].waitForNonExistence(timeout: 5))

        tap(app.buttons["More"])
        tap(app.buttons["Collapse all"])
        XCTAssertTrue(text(containing: "Llanowar Elves").waitForNonExistence(timeout: 5))
        // Lists may report headings as text, in capitals.
        let heading = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] 'creatures (5)'")).firstMatch
        XCTAssertTrue(heading.exists)
        screenshot("52 Collapsed")
        heading.tap()
        XCTAssertTrue(text(containing: "Llanowar Elves").waitForExistence(timeout: 5))
        tap(app.buttons["More"])
        tap(app.buttons["Expand all"])

        // Selecting, and clearing a copy of the deck.
        tap(app.buttons["More"])
        tap(app.buttons["Select cards"])
        XCTAssertTrue(text(containing: "0 selected").waitForExistence(timeout: 5))
        tap(text(containing: "Attercop"))
        XCTAssertTrue(text(containing: "1 selected").waitForExistence(timeout: 5))
        screenshot("54 Selecting in a deck")
        tap(app.buttons["Remove"])
        XCTAssertTrue(app.buttons["Remove 1 card"].waitForExistence(timeout: 5))
        screenshot("55 Removing")
        // Tapping outside closes the question without removing anything.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15)).tap()
        XCTAssertTrue(app.buttons["Remove 1 card"].waitForNonExistence(timeout: 5))
        tap(app.buttons["Done"])
        XCTAssertTrue(app.buttons["More"].waitForExistence(timeout: 5))
        for _ in 0..<4 where !isOnScreen(text(containing: "30 of 60 cards")) { app.swipeDown() }
        XCTAssertTrue(text(containing: "30 of 60 cards").exists)

        tap(app.buttons["Suggest swaps"])
        XCTAssertTrue(text(containing: "None of your other cards").waitForExistence(timeout: 10))
        let toBuy = app.buttons["See cards to buy: Removal"]
        for _ in 0..<4 where !isOnScreen(toBuy) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(toBuy.exists)
        screenshot("57 Still low or weak")
        let shopSwitch = app.switches["Include cards to buy"]
        for _ in 0..<4 where !isOnScreen(shopSwitch) { app.swipeDown() }
        shopSwitch.switches.firstMatch.tap()
        let swap = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Swap '")).firstMatch
        XCTAssertTrue(swap.waitForExistence(timeout: 40))
        screenshot("53 Swaps")
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Take out'")).firstMatch)
        XCTAssertTrue(app.navigationBars["Take out"].waitForExistence(timeout: 5))
        screenshot("58 Card to take out")
        app.swipeLeft()
        XCTAssertTrue(app.navigationBars["Put in"].waitForExistence(timeout: 5))
        screenshot("59 Card to put in")
        app.swipeRight()
        XCTAssertTrue(app.navigationBars["Take out"].waitForExistence(timeout: 5))
        tap(app.buttons["Close"])
        XCTAssertTrue(app.buttons["Close"].waitForNonExistence(timeout: 5))
        tap(swap)
        tap(app.buttons["Undo the last swap"])
        XCTAssertTrue(app.buttons["Undo the last swap"].waitForNonExistence(timeout: 5))
        tap(app.buttons["Done"])
        XCTAssertTrue(app.buttons["Done"].waitForNonExistence(timeout: 5))

        tap(app.buttons["Check the balance"])
        XCTAssertTrue(text(containing: "Average cost").waitForExistence(timeout: 5) || app.staticTexts["Removal"].exists)
        screenshot("30 Balance")
        for _ in 0..<5 where !text(containing: "can block flyers").exists { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(text(containing: "can block flyers").exists)
        screenshot("31 Balance, further down")
        tap(app.buttons["Done"])
        tap(app.buttons["Suggest cards"])
        tap(app.buttons["Cards to buy"])
        XCTAssertTrue(text(containing: "Highest price").waitForExistence(timeout: 5))
        XCTAssertTrue(text(containing: "Removal: you have").waitForExistence(timeout: 30))
        screenshot("32 Suggestions")
        app.swipeUp()
        screenshot("33 Suggestions, further down")
        tap(app.buttons["Done"])
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(text(containing: "Standard, 30 of 60").waitForExistence(timeout: 5))
        screenshot("34 Decks")
    }

    func testFillingADeck() {
        launch()
        tap(app.tabBars.buttons["Binders & Decks"])
        tap(app.buttons["New deck"])
        tap(app.buttons["Casual"])
        tap(app.buttons["Create"])
        tap(app.buttons["Suggest cards"])
        XCTAssertTrue(app.buttons["Fill the deck from my cards"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Fill the deck from my cards"].isEnabled) // no colors yet
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Use'")).firstMatch)
        screenshot("35 Before filling")
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Llanowar Elves'")).firstMatch)
        XCTAssertTrue(app.navigationBars["Llanowar Elves"].waitForExistence(timeout: 5))
        screenshot("67 Suggestion to read")
        app.swipeLeft()
        XCTAssertTrue(app.navigationBars["Shivan Fire"].waitForExistence(timeout: 5))
        tap(app.buttons["Close"])
        XCTAssertTrue(app.buttons["Close"].waitForNonExistence(timeout: 5))
        tap(app.buttons["Fill the deck from my cards"])
        XCTAssertTrue(app.buttons["Undo"].waitForExistence(timeout: 5))
        screenshot("36 Filled")
        tap(app.buttons["Undo"])
        tap(app.buttons["Fill the deck from my cards"])
        XCTAssertTrue(app.buttons["Undo"].waitForExistence(timeout: 5))
        tap(app.buttons["Done"])
        XCTAssertTrue(app.buttons["Done"].waitForNonExistence(timeout: 5))

        // Get the cards out by binder, then by color.
        let groupings = app.segmentedControls.firstMatch
        for _ in 0..<4 where !isOnScreen(groupings) { app.swipeUp(velocity: .slow) }
        tap(groupings.buttons["Binder"])
        let elves = app.buttons["Check off Llanowar Elves"]
        for _ in 0..<4 where !isOnScreen(elves) { app.swipeUp(velocity: .slow) }
        tap(elves)
        XCTAssertTrue(elves.isSelected)
        screenshot("64 By binder")
        for _ in 0..<4 where !isOnScreen(groupings) { app.swipeDown(velocity: .slow) }
        XCTAssertTrue(app.staticTexts["4 of 6 checked"].exists)
        tap(groupings.buttons["Color"])
        for _ in 0..<4 where !isOnScreen(elves) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(elves.isSelected)
        screenshot("65 By color")
        for _ in 0..<4 where !isOnScreen(groupings) { app.swipeDown(velocity: .slow) }
        tap(app.buttons["Clear checks"])
        XCTAssertTrue(app.staticTexts["0 of 6 checked"].waitForExistence(timeout: 5))
        tap(app.buttons.matching(NSPredicate(format: "label CONTAINS 'All colors' OR value CONTAINS 'All colors'")).firstMatch)
        // The deck's colors have the same names.
        app.buttons.matching(identifier: "Red").allElementsBoundByIndex.last { $0.isHittable }?.tap()
        XCTAssertTrue(elves.waitForNonExistence(timeout: 5))
        screenshot("66 Only red")
        tap(groupings.buttons["Type"])
        for _ in 0..<4 where !isOnScreen(app.buttons["Suggest swaps"]) { app.swipeDown() }

        XCTAssertTrue(app.buttons["Suggest swaps"].exists)
        tap(app.buttons["More"])
        tap(app.buttons["Clear deck…"])
        XCTAssertTrue(app.buttons["Clear deck"].waitForExistence(timeout: 5))
        screenshot("56 Clearing a deck")
        tap(app.buttons["Clear deck"])
        XCTAssertTrue(app.buttons["Suggest swaps"].waitForNonExistence(timeout: 5)) // only shown if there are cards

        for _ in 0..<4 where !isOnScreen(text(containing: "All my cards")) { app.swipeDown() }
        // The sample binder is empty.
        tap(text(containing: "All my cards"))
        let binder = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Trade binder'")).firstMatch
        tap(binder)
        XCTAssertTrue(binder.isSelected)
        screenshot("43 Choosing binders")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(text(containing: "Only these cards are offered").waitForExistence(timeout: 5))
        screenshot("44 From a binder")
        tap(app.buttons["Suggest cards"])
        XCTAssertTrue(text(containing: "No other cards in the binders you chose fit").waitForExistence(timeout: 5))
    }

    func testAddingToAFullDeck() {
        launch(withFullDeck: true)
        tap(app.tabBars.buttons["Binders & Decks"])
        tap(text(containing: "Full deck"))
        XCTAssertTrue(text(containing: "60 of 60 cards").waitForExistence(timeout: 5))
        tap(app.buttons["Check the balance"])
        tap(app.buttons["Find cards for Removal"])
        tap(app.buttons["Add Shivan Fire"])
        XCTAssertTrue(app.navigationBars["Make room"].waitForExistence(timeout: 5))
        let swap = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Swap '")).firstMatch
        XCTAssertTrue(swap.waitForExistence(timeout: 10))
        screenshot("61 Make room")
        tap(swap)
        XCTAssertTrue(app.navigationBars["Make room"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Undo the last swap"].waitForExistence(timeout: 5))
        screenshot("62 Made room")
        tap(app.buttons["Undo the last swap"])
        XCTAssertTrue(app.buttons["Undo the last swap"].waitForNonExistence(timeout: 5))
        // The only card of the user's that draws is blue.
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Looking for'")).firstMatch)
        tap(app.buttons["Card draw"])
        XCTAssertTrue(app.buttons["See cards to buy"].waitForExistence(timeout: 5))
        screenshot("63 Nothing owned")
    }

    /// Needs a network connection.
    func testPrereleaseDeck() {
        launch(cameraShowing: "https://api.scryfall.com/cards/m10/146?format=image&version=large")
        tap(app.tabBars.buttons["Binders & Decks"])
        tap(app.buttons["New deck"])
        tap(app.buttons["Prerelease"])
        screenshot("37 New prerelease")
        tap(app.buttons["Create"])
        XCTAssertTrue(text(containing: "0 of 40 cards").waitForExistence(timeout: 5))
        XCTAssertTrue(text(containing: "40 cards short").exists)
        screenshot("38 Prerelease deck")
        tap(app.buttons["Scan the cards you opened"])
        XCTAssertTrue(text(containing: "You have 1").waitForExistence(timeout: 90))
        screenshot("39 Scan into the pool")
        tap(app.tabBars.buttons["Binders & Decks"])
        tap(app.buttons["Suggest cards"])
        XCTAssertTrue(text(containing: "Lightning Bolt").waitForExistence(timeout: 5))
        XCTAssertFalse(text(containing: "Llanowar Elves").exists) // owned, but not opened at the event
        tap(app.buttons["Done"])
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(text(containing: "Prerelease, 0 of 40").waitForExistence(timeout: 5))
        screenshot("40 Short decks")
    }

    /// Looks cards up on Scryfall, so it needs a network connection.
    func testFindingACommander() {
        launch(importing: "1 Krenko, Mob Boss\n1 Omnath, Locus of Mana\n1 Atraxa, Praetors' Voice")
        tap(app.buttons["More"])
        tap(app.buttons["Import…"])
        let add = app.buttons["Add 3 cards"]
        XCTAssertTrue(add.waitForExistence(timeout: 30))
        add.tap()
        XCTAssertTrue(add.waitForNonExistence(timeout: 10))
        tap(app.buttons["Sort"])
        tap(app.buttons["Commanders first"])
        let heading = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] 'commanders (3)'")).firstMatch
        XCTAssertTrue(heading.waitForExistence(timeout: 5))
        screenshot("60 Commanders first")
        tap(app.buttons["Sort"])
        tap(app.buttons["Date added"]) // the choice is remembered, and would affect other tests
        tap(app.tabBars.buttons["Binders & Decks"])
        tap(app.buttons["New deck"])
        tap(app.buttons["Create"])
        tap(app.buttons["Choose a commander"])
        tap(app.buttons["Sort"])
        tap(app.buttons["Mana cost"])
        XCTAssertTrue(text(containing: "Costs 3 mana").waitForExistence(timeout: 5))
        screenshot("41 Commanders")
        tap(app.buttons["Show the card bigger"].firstMatch)
        tap(app.buttons["Close"])
        XCTAssertTrue(app.buttons["Close"].waitForNonExistence(timeout: 5))
        let search = app.searchFields["Name or type"]
        tap(search)
        search.typeText("krenko")
        XCTAssertTrue(text(containing: "Krenko, Mob Boss").waitForExistence(timeout: 5))
        XCTAssertFalse(text(containing: "Omnath").exists)
        tap(text(containing: "Krenko, Mob Boss"))
        XCTAssertTrue(app.buttons["Change commander"].waitForExistence(timeout: 5))
        tap(app.buttons["Suggest cards"])
        XCTAssertTrue(text(containing: "Shivan Fire").waitForExistence(timeout: 5))
        screenshot("42 Suggestions by type")
    }

    /// Needs a network connection.
    func testScanningIntoABinder() {
        launch(cameraShowing: "https://api.scryfall.com/cards/m10/146?format=image&version=large")
        tap(app.tabBars.buttons["Binders & Decks"])
        tap(text(containing: "Trade binder"))
        tap(app.buttons["Scan cards into this binder"])
        XCTAssertTrue(text(containing: "You have 1").waitForExistence(timeout: 90))
        tap(app.tabBars.buttons["Binders & Decks"])
        XCTAssertTrue(text(containing: "Magic 2010 #146").waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Scan cards into this binder"].exists)
        screenshot("46 Scanned into a binder")
        tap(app.buttons["Make a deck from this binder"])
        screenshot("47 Deck from a binder")
        tap(app.buttons["Create"])
        XCTAssertTrue(app.buttons["Suggest swaps"].waitForExistence(timeout: 5))
        let heading = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] 'instants and sorceries (1)'")).firstMatch
        for _ in 0..<4 where !heading.exists { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(heading.exists)
        screenshot("48 The deck")
    }

    func testHoldingABinder() {
        launch(largeText: true)
        tap(app.tabBars.buttons["Binders & Decks"])
        let binder = text(containing: "Trade binder")
        XCTAssertTrue(binder.waitForExistence(timeout: 5))
        binder.press(forDuration: 1.5)
        XCTAssertTrue(app.buttons["Scan cards into this binder"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Make a deck from this binder"].isEnabled) // it's empty
        screenshot("49 Binder menu")
        tap(app.buttons["Rename…"])
        XCTAssertTrue(app.navigationBars["Rename Trade binder"].waitForExistence(timeout: 5))
        let name = app.textFields["Name"]
        tap(name)
        name.typeText(" page")
        screenshot("68 Naming a binder")
        tap(app.buttons["Save"])
        XCTAssertTrue(text(containing: "Trade binder page").waitForExistence(timeout: 5))
    }

    func testChecklistOfACommanderDeck() {
        launch(withChecklist: true)
        tap(app.tabBars.buttons["Binders & Decks"])
        tap(text(containing: "Checklist"))
        XCTAssertTrue(app.buttons["Change commander"].waitForExistence(timeout: 5))
        let groupings = app.segmentedControls.firstMatch
        for _ in 0..<5 where !isOnScreen(groupings) { app.swipeUp(velocity: .slow) }
        tap(groupings.buttons["Binder"])
        // Opt is in both binders. Checking one checks the other, and it counts once.
        let opts = app.buttons.matching(identifier: "Check off Opt")
        for _ in 0..<4 where opts.count < 2 { app.swipeUp(velocity: .slow) }
        XCTAssertEqual(opts.count, 2)
        XCTAssertFalse(app.buttons["Check off Test Boss"].exists)
        XCTAssertFalse(app.buttons["Change commander"].exists)
        opts.element(boundBy: 1).tap()
        XCTAssertTrue(opts.element(boundBy: 0).isSelected)
        screenshot("69 Checklist")
        for _ in 0..<4 where !isOnScreen(groupings) { app.swipeDown(velocity: .slow) }
        XCTAssertTrue(app.staticTexts["1 of 3 checked"].exists)
        // Blue shows the card that's blue and green too.
        tap(app.buttons.matching(NSPredicate(format: "label CONTAINS 'All colors' OR value CONTAINS 'All colors'")).firstMatch)
        app.buttons.matching(identifier: "Blue").allElementsBoundByIndex.last { $0.isHittable }?.tap()
        XCTAssertTrue(app.buttons["Check off Llanowar Elves"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Check off Test Gold"].exists)
        XCTAssertFalse(app.buttons["Check off Test Boss"].exists)
        screenshot("70 Blue cards")
    }

    func testLanguageFilter() {
        launch()
        tap(text(containing: "Opt, "))
        app.swipeUp()
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Language'")).firstMatch)
        tap(app.buttons["Italian"])
        app.navigationBars.buttons.firstMatch.tap()
        tap(app.buttons["Filter"])
        app.swipeUp()
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Language'")).firstMatch)
        XCTAssertTrue(app.switches["Italian"].waitForExistence(timeout: 5))
        app.switches["Italian"].switches.firstMatch.tap()
        screenshot("25 Languages")
        app.navigationBars.buttons.firstMatch.tap()
        tap(app.buttons["Done"])
        XCTAssertTrue(text(containing: "1 card, 1 unique").waitForExistence(timeout: 5))
        XCTAssertTrue(text(containing: "Italian").exists)
        screenshot("26 Italian only")
    }

    func testExport() {
        launch()
        tap(app.buttons["More"])
        tap(app.buttons["Export…"])
        tap(app.buttons["Export backup"])
        XCTAssertTrue(text(containing: "MTG collection 20").waitForExistence(timeout: 20))
        screenshot("23 Share")
    }

    /// Needs a network connection.
    func testHintForMoreCopies() {
        launch(cameraShowing: "https://api.scryfall.com/cards/m10/146?format=image&version=large")
        tap(app.tabBars.buttons["Scan"])
        XCTAssertTrue(app.staticTexts["Same card?"].waitForExistence(timeout: 90))
        screenshot("24 Same card")
        tap(app.buttons["Increment"])
        XCTAssertTrue(text(containing: "You have 2").waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["2 scanned"].exists)
    }

    func testSwipingBetweenCardsAndLongPress() {
        launch()
        tap(text(containing: "Opt, ")) // second of three
        XCTAssertTrue(app.navigationBars["Opt"].waitForExistence(timeout: 5))
        XCTAssertTrue(text(containing: "2 of 3").exists)
        app.swipeLeft()
        XCTAssertTrue(app.navigationBars["Llanowar Elves"].waitForExistence(timeout: 5))
        screenshot("10 Swiped")
        app.swipeRight()
        XCTAssertTrue(app.navigationBars["Opt"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()

        XCTAssertTrue(text(containing: "Opt, ").waitForExistence(timeout: 5))
        text(containing: "Opt, ").press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Add one copy"].waitForExistence(timeout: 5))
        screenshot("11 Long press")
        app.buttons["Add one copy"].tap()
        XCTAssertTrue(text(containing: "8 cards").waitForExistence(timeout: 5))
        text(containing: "Opt, ").press(forDuration: 1.2)
        tap(app.buttons["Select"])
        XCTAssertTrue(text(containing: "1 selected").waitForExistence(timeout: 5))
        tap(app.buttons["Select all"])
        XCTAssertTrue(text(containing: "3 selected").waitForExistence(timeout: 5))
        screenshot("12 Select all")
    }

    /// A picture stands in for the camera. Needs a network connection.
    func testScanningLeavesTheAppResponsive() {
        launch(cameraShowing: "https://api.scryfall.com/cards/m10/146?format=image&version=large")
        tap(app.tabBars.buttons["Scan"])
        // Leave and come back while the camera is starting.
        tap(app.tabBars.buttons["Collection"])
        XCTAssertTrue(text(containing: "7 cards").waitForExistence(timeout: 5))
        tap(app.tabBars.buttons["Scan"])
        XCTAssertTrue(text(containing: "You have 1").waitForExistence(timeout: 60))
        XCTAssertTrue(app.staticTexts["Added"].waitForExistence(timeout: 2))
        screenshot("13 Scanned")
        tap(app.tabBars.buttons["Collection"])
        XCTAssertTrue(text(containing: "8 cards").waitForExistence(timeout: 5))
        XCTAssertTrue(text(containing: "Magic 2010 #146").exists)
        tap(app.tabBars.buttons["Binders & Decks"])
        XCTAssertTrue(text(containing: "Trade binder").waitForExistence(timeout: 5))

        tap(app.tabBars.buttons["Scan"])
        tap(app.buttons["1 scanned"])
        XCTAssertTrue(text(containing: "Magic 2010 #146").waitForExistence(timeout: 5))
        screenshot("22 Scan list")
        tap(app.buttons["Start over"])
        XCTAssertTrue(text(containing: "Nothing scanned yet").waitForExistence(timeout: 5))
        tap(app.buttons["Done"])
        tap(app.tabBars.buttons["Collection"])
        XCTAssertTrue(text(containing: "8 cards, 4 unique").waitForExistence(timeout: 5))

        // Coming back doesn't show the last card again, or add it again while it's still in view.
        tap(app.tabBars.buttons["Scan"])
        XCTAssertTrue(text(containing: "Fit a card inside the frame").waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Added"].waitForExistence(timeout: 4))
        XCTAssertFalse(text(containing: "You have 1").exists)
        screenshot("21 Back to scanning")
        tap(app.tabBars.buttons["Collection"])
        XCTAssertTrue(text(containing: "8 cards").waitForExistence(timeout: 5))
    }

    /// Looks cards up on Scryfall, so it needs a network connection.
    func testImport() {
        launch(importing: "3 Lightning Bolt (M10) 146\n2 Counterspell\n1 Notacard Xyzzy")
        tap(app.buttons["More"])
        tap(app.buttons["Import…"])
        let add = app.buttons["Add 5 cards"]
        XCTAssertTrue(add.waitForExistence(timeout: 30))
        XCTAssertTrue(text(containing: "Notacard Xyzzy").exists)
        screenshot("8 Import")
        add.tap()
        XCTAssertTrue(text(containing: "12 cards").waitForExistence(timeout: 5))
        XCTAssertTrue(text(containing: "Lightning Bolt").exists)
        screenshot("9 Imported")
    }
}
