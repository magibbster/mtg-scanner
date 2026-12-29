import Foundation

/// Works out which printing a card is from whatever could be read at its bottom edge.
public enum PrintingMatcher {
    /// `foil` is what the user said about the card, because the camera can't tell.
    public static func match(_ printings: [ScryfallCard], smallPrint: String, language: String = "en", foil: Bool = false) -> ScanMatch {
        if printings.count == 1 { return .exact(printings[0]) }
        let details = CardTextParser.parse(smallPrint: smallPrint)
        let year = copyrightYear(in: smallPrint)
        let print = NameMatcher.key(smallPrint)

        var clues: [(ScryfallCard) -> Bool] = []
        if let set = details.setCode { clues.append { lookalike($0.set) == lookalike(set) } }
        if let number = details.collectorNumber { clues.append { $0.collectorNumber.filter(\.isNumber) == number } }
        if printings.contains(where: { isArtist(of: $0, in: print) }) { clues.append { isArtist(of: $0, in: print) } }
        // Sets released in January often carry the previous year.
        if let year { clues.append { [year, year + 1].contains(Int(($0.releasedAt ?? "").prefix(4))) } }

        // Rule out giant promos, and editions printed only in another language.
        var left = printings.filter { $0.oversized != true && ($0.lang == nil || $0.lang == "en" || $0.lang == language) }
        if left.isEmpty { left = printings }
        var helpful = 0, contradictory = 0
        for clue in clues {
            let matching = left.filter(clue)
            if matching.isEmpty {
                contradictory += 1 // probably misread
            } else {
                left = matching
                helpful += 1
            }
        }
        if helpful == 0 { return .choosePrinting(likely: [], others: printings) }

        // Some printings exist only as foil, or never as foil.
        let rightFinish = left.filter { card in card.availableFinishes.contains { ($0 != .nonfoil) == foil } }
        if !rightFinish.isEmpty { left = rightFinish }

        if left.count == 1, helpful >= 2 || (helpful == 1 && contradictory == 0) { return .exact(left[0]) }
        if left.count == printings.count { return .choosePrinting(likely: [], others: printings) }
        let likely = Set(left.map(\.id))
        return .choosePrinting(likely: left, others: printings.filter { !likely.contains($0.id) })
    }

    static func isArtist(of card: ScryfallCard, in print: String) -> Bool {
        card.allArtists.contains { artist in
            let key = NameMatcher.key(artist)
            return key.count >= 5 && print.contains(key)
        }
    }

    /// The last year in a line such as "™ & © 1993-2007 Wizards of the Coast".
    static func copyrightYear(in smallPrint: String) -> Int? {
        smallPrint.uppercased().split(whereSeparator: \.isNewline)
            .filter { line in ["©", "WIZ", "COAST"].contains { line.contains($0) } }
            .flatMap { $0.matches(of: #/(?:19|20)\d\d/#).compactMap { Int($0.output) } }
            .max()
    }

    /// Set codes with characters that are easily confused made equal.
    private static func lookalike(_ code: String) -> String {
        String(code.uppercased().map { ["0": "O", "Q": "O", "1": "I", "L": "I", "5": "S", "8": "B", "2": "Z"][$0] ?? $0 })
    }
}
