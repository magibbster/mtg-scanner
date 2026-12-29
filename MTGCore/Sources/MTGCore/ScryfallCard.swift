import Foundation

/// Scryfall reports prices as strings (or null when it has none).
public struct CardPrices: Codable, Hashable, Sendable {
    public var usd: String?
    public var usdFoil: String?
    public var usdEtched: String?
    public var eur: String?
    public var eurFoil: String?

    enum CodingKeys: String, CodingKey {
        case usd, eur
        case usdFoil = "usd_foil"
        case usdEtched = "usd_etched"
        case eurFoil = "eur_foil"
    }

    public init(usd: String? = nil, usdFoil: String? = nil, usdEtched: String? = nil,
                eur: String? = nil, eurFoil: String? = nil) {
        self.usd = usd
        self.usdFoil = usdFoil
        self.usdEtched = usdEtched
        self.eur = eur
        self.eurFoil = eurFoil
    }

    /// The price for exactly this finish, or nil. It never substitutes another finish's price.
    public func price(for finish: Finish, in currency: Currency) -> Decimal? {
        let raw: String?
        switch (currency, finish) {
        case (.usd, .nonfoil): raw = usd
        case (.usd, .foil): raw = usdFoil
        case (.usd, .etched): raw = usdEtched
        case (.eur, .nonfoil): raw = eur
        case (.eur, .foil): raw = eurFoil
        case (.eur, .etched): raw = nil
        }
        return raw.flatMap { Decimal(string: $0, locale: Locale(identifier: "en_US_POSIX")) }
    }
}

/// One printing of a card, as returned by api.scryfall.com.
public struct ScryfallCard: Codable, Identifiable, Hashable, Sendable {
    public struct ImageURIs: Codable, Hashable, Sendable {
        public var small: URL?
        public var normal: URL?
    }

    public struct Face: Codable, Hashable, Sendable {
        public var name: String
        public var colors: [String]?
        public var artist: String?
        public var imageURIs: ImageURIs?
        public var printedName: String?
        public var manaCost: String?
        public var oracleText: String?

        enum CodingKeys: String, CodingKey {
            case name, colors, artist
            case manaCost = "mana_cost"
            case oracleText = "oracle_text"
            case printedName = "printed_name"
            case imageURIs = "image_uris"
        }
    }

    public var id: String
    public var name: String
    public var set: String
    public var setName: String
    public var collectorNumber: String
    public var rarity: String
    public var typeLine: String?
    public var manaValue: Double?
    public var colors: [String]?
    public var finishes: [String]?
    public var releasedAt: String?
    public var artist: String?
    public var lang: String?
    public var oversized: Bool?
    public var prices: CardPrices
    public var imageURIs: ImageURIs?
    public var faces: [Face]?
    public var scryfallURI: URL?
    /// The name in the card's own language, if that isn't English.
    public var printedName: String?
    public var manaCost: String?
    public var oracleText: String?
    public var power: String?
    public var colorIdentity: [String]?
    /// "legal", "not_legal", "banned" or "restricted" for each format.
    public var legalities: [String: String]?
    public var edhrecRank: Int?
    public var gameChanger: Bool?

    enum CodingKeys: String, CodingKey {
        case id, name, set, rarity, colors, finishes, prices, artist, lang, oversized, power, legalities
        case manaCost = "mana_cost"
        case oracleText = "oracle_text"
        case colorIdentity = "color_identity"
        case edhrecRank = "edhrec_rank"
        case gameChanger = "game_changer"
        case setName = "set_name"
        case collectorNumber = "collector_number"
        case typeLine = "type_line"
        case manaValue = "cmc"
        case releasedAt = "released_at"
        case imageURIs = "image_uris"
        case faces = "card_faces"
        case scryfallURI = "scryfall_uri"
        case printedName = "printed_name"
    }

    /// Double-faced cards carry colours and images on their faces, not at the top level.
    public var allColors: [String] {
        if let colors { return colors }
        let faceColors = Set((faces ?? []).flatMap { $0.colors ?? [] })
        return CardColor.allCases.map(\.rawValue).filter(faceColors.contains)
    }

    var printedNames: [String] {
        [printedName].compactMap { $0 } + (faces ?? []).compactMap(\.printedName)
    }

    public var allArtists: [String] {
        artist.map { [$0] } ?? (faces ?? []).compactMap(\.artist)
    }

    public var smallImage: URL? { imageURIs?.small ?? faces?.first?.imageURIs?.small }
    public var normalImage: URL? { imageURIs?.normal ?? faces?.first?.imageURIs?.normal }

    public var availableFinishes: [Finish] {
        let known = (finishes ?? []).compactMap(Finish.init(rawValue:))
        return known.isEmpty ? [.nonfoil] : known
    }

    /// The preferred finish if this printing exists in it, otherwise one that does exist.
    public func finish(preferring preferred: Finish) -> Finish {
        availableFinishes.contains(preferred) ? preferred : availableFinishes[0]
    }
}
