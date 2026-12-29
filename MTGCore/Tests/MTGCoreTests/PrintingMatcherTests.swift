import XCTest
@testable import MTGCore

final class PrintingMatcherTests: XCTestCase {
    func printing(_ set: String, _ number: String, _ year: String, _ artist: String) -> ScryfallCard {
        var card = makeCard("Bolt", id: set + number, set: set, number: number)
        card.releasedAt = year + "-06-01"
        card.artist = artist
        return card
    }

    lazy var printings = [
        printing("clu", "141", "2024", "Christopher Moeller"), printing("m11", "149", "2010", "Christopher Moeller"),
        printing("m10", "146", "2009", "Christopher Moeller"), printing("4ed", "208", "1995", "Christopher Rush"),
        printing("3ed", "162", "1994", "Christopher Rush"),
    ]

    func result(_ smallPrint: String) -> (exact: String?, likely: [String]) {
        switch PrintingMatcher.match(printings, smallPrint: smallPrint) {
        case .exact(let card): (card.set, [])
        case .choosePrinting(let likely, let others):
            { XCTAssertEqual(likely.count + others.count, printings.count); return (nil, likely.map(\.set)) }()
        }
    }

    func testNumberWithoutSet() {
        XCTAssertEqual(result("Christopher Moeller\n™ & © 1993-2009 Wizards of the Coast LLC 146/249").exact, "m10")
        XCTAssertEqual(result("146/249").exact, "m10")
    }

    func testMisreadSetCode() {
        XCTAssertEqual(result("146/249 C\nM1O • EN").exact, "m10")
    }

    func testArtistAndYear() {
        XCTAssertEqual(result("Illus. Christopher Rush\n© 1995 Wizards of the Coast, Inc.").exact, "4ed")
        XCTAssertEqual(result("Illus. Christopher Rush").likely, ["4ed", "3ed"])
    }

    func testLanguageSizeAndFinishBreakTies() {
        var foreign = printing("4bb", "208", "1995", "Christopher Rush"); foreign.lang = "es"
        var giant = printing("p09", "146", "2009", "Christopher Moeller"); giant.oversized = true
        var foilOnly = printing("pd2", "17", "2010", "Christopher Moeller"); foilOnly.finishes = ["foil"]
        printings += [foreign, giant, foilOnly]
        XCTAssertEqual(result("Christopher Rush © 1995 Wizards").exact, "4ed")
        XCTAssertEqual(result("146/249").exact, "m10")
        XCTAssertEqual(result("Christopher Moeller © 2010 Wizards").exact, "m11")
        guard case .choosePrinting(let likely, _) = PrintingMatcher.match(printings, smallPrint: "Christopher Moeller © 2010 Wizards", foil: true)
        else { return XCTFail() }
        XCTAssertEqual(likely.map(\.set), ["m11", "pd2"])
    }

    func testContradictionsAndNothingAreLeftToTheUser() {
        XCTAssertNil(result("146/249\nXYZ • EN").exact)
        XCTAssertEqual(result("146/249\nXYZ • EN").likely, ["m10"])
        XCTAssertEqual(result("").likely, [])
        XCTAssertNil(result("").exact)
    }
}

#if canImport(Vision)
import CoreImage

/// Reads pictures of real cards from Scryfall, laid at a slight angle on a table. Needs a network connection.
final class CardPhotoReaderTests: XCTestCase {
    func testRegionFollowsAspectFill() {
        let region = CardPhotoReader.region(of: CGRect(x: 0, y: 0, width: 100, height: 100), inViewOf: CGSize(width: 100, height: 100),
                                            photoSize: CGSize(width: 300, height: 400))
        XCTAssertEqual(region.minX, 0, accuracy: 0.001)
        XCTAssertEqual(region.minY, 0.125, accuracy: 0.001)
        XCTAssertEqual(region.height, 0.75, accuracy: 0.001)
    }

    func testZoomKeepsCardInFocus() {
        func zoom(_ focus: Double) -> Double { CardPhotoReader.zoom(minimumFocusDistance: focus, fieldOfView: 43, cardShareOfWidth: 0.8) }
        XCTAssertEqual(zoom(-1), 1) // unknown
        XCTAssertEqual(zoom(80), 1)
        XCTAssertEqual(zoom(200), 2.2, accuracy: 0.05)
        XCTAssertEqual(zoom(5000), 3)
    }

    func testIdentifiesRealCardsFromPhotosAndNameAlone() async throws {
        let client = ScryfallClient()
        var exact = 0
        // Two from 2026, one with the author's name on top. Then from 2023, 2018, 2010, 2009, 2003, 1999, 1997, 1995 and 1994, all printed many times.
        let samples = [("hob", "247"), ("hob", "234"), ("woe", "264"), ("dom", "168"), ("m11", "149"), ("m10", "146"), ("8ed", "260"), ("6ed", "61"), ("5ed", "77"),
                       ("4ed", "208"), ("3ed", "162")]
        for (set, number) in samples {
            let card = try await client.card(set: set, number: number)
            let (data, _) = try await URLSession.shared.data(from: XCTUnwrap(card.normalImage).largeVersion)
            let photo = try XCTUnwrap(Self.photo(of: XCTUnwrap(CIImage(data: data))))
            let start = Date()
            let look = CardPhotoReader.read(CIImage(cgImage: photo.image), cardRegion: photo.region)
            let time = Date().timeIntervalSince(start)
            let text = look.smallPrint
            // Cards without a set code are only noticed by their name.
            let readName = try XCTUnwrap(look.name, "No name on \(card.name) \(set), only \(look.titles)")
            let details = CardTextParser.parse(smallPrint: text)
            let reading = CardReading(name: look.name, setCode: details.setCode, collectorNumber: details.collectorNumber, language: details.language)
            let match = try await client.identify(reading, titles: look.titles, smallPrint: text)
            let outcome: String
            switch match {
            case .exact(let found):
                outcome = "exact \(found.set) \(found.collectorNumber)"
                XCTAssertEqual(found.id, card.id, "Wrong printing of \(card.name) from: \(text)")
                exact += 1
            case .choosePrinting(let likely, let others):
                outcome = "\(likely.count) likely of \(likely.count + others.count), right one among them: \(likely.contains { $0.id == card.id })"
            }
            print("PHOTO \(readName) \(set) \(number): \(outcome) | \(String(format: "%.2f s", time)) | \(text.replacingOccurrences(of: "\n", with: " / "))")
        }
        XCTAssertGreaterThanOrEqual(exact, 9)
    }

    private static func photo(of card: CIImage) -> (image: CGImage, region: CGRect)? {
        // The card covers 80% of the width, as it does in the app.
        let size = CGSize(width: card.extent.width / 0.8, height: card.extent.width / 0.8 * 1.6)
        let center = CGAffineTransform(translationX: -card.extent.midX, y: -card.extent.midY)
            .concatenating(CGAffineTransform(rotationAngle: 0.025))
            .concatenating(CGAffineTransform(translationX: size.width / 2, y: size.height / 2))
        let table = CIImage(color: CIColor(red: 0.55, green: 0.42, blue: 0.3)).cropped(to: CGRect(origin: .zero, size: size))
        let scene = card.transformed(by: center).composited(over: table).cropped(to: table.extent)
        let region = CGRect(x: 0.1, y: (1 - card.extent.height / size.height) / 2, width: 0.8, height: card.extent.height / size.height)
        return CIContext().createCGImage(scene, from: scene.extent).map { ($0, region) }
    }
}

private extension URL {
    /// Scryfall serves the same picture in several sizes, by folder name.
    var largeVersion: URL { URL(string: absoluteString.replacingOccurrences(of: "/normal/", with: "/large/"))! }
}
#endif
