import Foundation

/// What deck building needs to know about a card, whichever printing it is.
public struct CardFacts: Codable, Hashable, Sendable {
    /// Such as "{2}{B}{G}". Two-part cards have both, separated by "//".
    public var manaCost: String
    public var colorIdentity: [String]
    /// The formats this card may be played in, by Scryfall's names. Banned cards are left out.
    public var legalIn: Set<String>
    /// For cards that say how many a deck can have, and basic lands.
    public var copyLimit: Int?
    public var canBeCommander: Bool
    /// The rules text of both sides. Nil for cards saved before version 2.1 until their prices are next updated.
    public var text: String?
    public var power: Int?
    /// Its place among the cards most played in Commander. 1 is the most popular.
    public var popularity: Int?
    /// On the official list of especially strong Commander cards.
    public var isGameChanger: Bool?

    public init(manaCost: String = "", colorIdentity: [String] = [], legalIn: Set<String> = [],
                copyLimit: Int? = nil, canBeCommander: Bool = false, text: String? = nil, power: Int? = nil,
                popularity: Int? = nil, isGameChanger: Bool? = nil) {
        self.manaCost = manaCost
        self.colorIdentity = colorIdentity
        self.legalIn = legalIn
        self.copyLimit = copyLimit
        self.canBeCommander = canBeCommander
        self.text = text
        self.power = power
        self.popularity = popularity
        self.isGameChanger = isGameChanger
    }

    static let unlimited = 9999
}

extension ScryfallCard {
    /// Nil if the data doesn't say where the card is legal.
    public var facts: CardFacts? {
        guard let legalities else { return nil }
        let text = ([oracleText] + (faces ?? []).map(\.oracleText)).compactMap { $0 }.joined(separator: "\n")
        let type = typeLine ?? ""
        let front = type.components(separatedBy: " // ")[0]

        var limit: Int?
        if type.hasPrefix("Basic ") || text.contains("A deck can have any number of cards named") {
            limit = CardFacts.unlimited
        } else if let match = text.firstMatch(of: #/A deck can have up to (\w+) cards named/#) {
            limit = ["seven": 7, "nine": 9][String(match.1)]
        }
        let canLead = front.contains("Legendary")
            && (front.contains("Creature") || (power != nil && (front.contains("Vehicle") || front.contains("Spacecraft"))))
        return CardFacts(
            manaCost: manaCost ?? (faces ?? []).compactMap(\.manaCost).filter { !$0.isEmpty }.joined(separator: " // "),
            colorIdentity: colorIdentity ?? allColors,
            legalIn: Set(legalities.filter { $0.value == "legal" || $0.value == "restricted" }.keys)
                .intersection(DeckFormat.allCases.compactMap(\.scryfallName)),
            copyLimit: limit,
            canBeCommander: canLead || text.contains("can be your commander"),
            text: text, power: power.flatMap { Int($0) }, popularity: edhrecRank, isGameChanger: gameChanger)
    }
}
