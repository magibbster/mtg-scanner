import Foundation

/// A job that every deck needs some cards for.
public enum CardRole: String, CaseIterable, Sendable {
    case ramp = "Extra mana", draw = "Card draw", removal = "Removal", boardWipe = "Board wipes", protection = "Protection"

    /// The tag the community on Scryfall gives these cards.
    var tag: String {
        switch self {
        case .ramp: "ramp"
        case .draw: "draw"
        case .removal: "removal"
        case .boardWipe: "board-wipe"
        case .protection: "protects-creature"
        }
    }

    // Compared with the community's tags for about 160 cards: nearly all agree.
    fileprivate var patterns: [NSRegularExpression] { Self.compiled[self]! }
    private static let compiled: [CardRole: [NSRegularExpression]] = [
        .ramp: [
            #"add (\{|one mana|two mana|x mana|an amount|that much)"#,
            #"search your library for [^.]*(land|forest|swamp|plains|island|mountain)[^.]*onto the battlefield"#,
            #"creates? [^.]*treasure"#, #"additional land"#, #"(?<!this spell )costs? \{\w\} less to cast"#,
            #"put (a|up to \w+) land cards? from your hand onto"#,
        ],
        .draw: [
            #"(?<!whenever )(?<!when )(?<!would )\byou draw\b(?! your \w+ card)"#, #"(?<!opponent )(?<!player )(?<!whenever you )(?<!when you )(?<!would )\bdraws? (a|two|three|four|five|six|seven|x|\d+|that many|an additional|cards)\b(?! card each turn)"#,
            #"you may (play|cast) (that card|those cards|it|them|cards exiled)"#, #"\b(recruit|connives?)\b"#,
            #"(?<!basic land card, reveal it, )put (that card|it|one of them|one|two|them|those cards|that pile|any number)[^.]{0,30} into your hand"#,
        ],
        .removal: [
            #"(destroy|exile) (up to \w+ )?(other )?(another )?target (?!card|player)(?![^.]*\bcards? (with|from|in)\b)"#,
            #"deals? .{0,50}damage (?!to (a|one or more) (player|opponent))[^.\n]{0,140}(target (?!player|opponent)|any target)"#,
            #"target creature[^.]* gets? [+-]\w+/-(?!0)"#, #"\bfights? "#, #"counter target"#,
            #"(return|put) (up to \w+ )?(other )?target [^.]*(owner|library)"#, #"target creature's owner puts"#,
            #"(target|each|that) (player|opponent) sacrifices"#,
            #"enchanted (creature|permanent) (can't (attack|block)|gets [+-]\w+/-(?!0)|loses all abilities)"#,
        ],
        .boardWipe: [
            #"(destroy|exile) (all|each) (?!target)([\w-]+,? ){0,3}?(creatures?|permanents?|artifacts?)\b(?! cards?| tokens? you| you control)"#,
            #"damage [^.]*to each (?!opponent\.|player\.)[^.]*\bcreature\b(?! you control)"#,
            #"-1/-1 counters? on each [^.]*creature\b(?! you control)"#,
            #"\b(all|each) ([\w-]+ ){0,2}creatures?\b[^.]{0,80} gets?( twice)? [+-]\w+/-(?!0)"#,
            #"creatures (you don't control|(target player|your opponents) controls?|that aren't [^.]*|other than [^.]*) get [+-]\w+/-(?!0)"#,
            #"returns? (all|each) (?!of )([\w-]+,? ){0,3}?(creatures?|permanents?)\b(?! cards?| you control)[^.]* owner"#,
            #"(sacrifices?|destroys?) the rest|each (player|opponent)[^.]* sacrifices all "#,
            #"(destroy|exile|return|damage to) target (creature|nonland permanent)[\s\S]*\boverload \{"#,
        ],
        // Keeps the user's other creatures safe. Cards that only protect themselves don't count.
        .protection: [
            #"\b((target|another target|each other|other|all|those|enchanted|equipped|commander) [^.:\n]*|(creatures?|permanents?|commanders?|tokens?)( tokens?)? you (control|own)[^.:\n]*|\btarget [^\n]*\. (it|that creature|they) (also )?)\b(gains?|has|have) [^.:\n]*(?<!lose )\b(hexproof|indestructible|shroud|ward|protection from)\b"#,
            #"target creature[^.\n]* gains? "when this creature dies, return"#,
            #"when(ever)? (enchanted (creature|permanent)|a creature you control|(this creature or )?another [^.,]*creature you control)[^.,]* dies[^.]*, return (it|that card)"#,
            #"(put|target) [^\n]*target creature[^\n]*\. it phases out|equipped creature phases out"#,
            #"exile (another )?target (nontoken )?(artifact or )?creature( or enchantment)?, then return"#,
            #"(target|all|each|any number of target|other) [^.\n]*(creatures?|permanents?)[^.\n]* phases? out"#,
            #"regenerate (another )?(target|each|enchanted|equipped)"#, #"\b(umbra|totem) armor\b"#,
            #"exile (up to \w+ |any number of |another |one or more )?(other )?(target )?[^.\n]*(creatures?|permanents?) you (control|own)\b[^.\n]*[.,] (then )?(return|at the beginning)"#,
            #"prevent all [^.\n]*damage that would be dealt [^.\n]*to [^.\n]*creatures? you control"#,
            #"(target creature|creatures you control)[^.\n]* can't be the targets?"#,
            #"put (a|an) (indestructible|hexproof|shield) counter on (target|another|each|up to)"#,
        ],
    ].mapValues { $0.map { try! NSRegularExpression(pattern: $0) } }
}

/// Something decks are built around.
enum Theme: CaseIterable {
    case bigCreatures, counters, tokens, artifacts, equipment, enchantments, graveyard, sacrifice, lifegain, spells, lands, food, ring

    var label: String {
        switch self {
        case .bigCreatures: "big creatures"
        case .counters: "+1/+1 counters"
        case .tokens: "tokens"
        case .artifacts: "artifacts"
        case .equipment: "equipment"
        case .enchantments: "enchantments"
        case .graveyard: "the graveyard"
        case .sacrifice: "sacrificing creatures"
        case .lifegain: "gaining life"
        case .spells: "instants and sorceries"
        case .lands: "playing lands"
        case .food: "Food"
        case .ring: "the Ring"
        }
    }

    /// Finds cards for this theme on Scryfall.
    var search: String {
        switch self {
        case .bigCreatures: "(t:creature pow>=4 mv<=5)"
        case .counters: "o:\"+1/+1 counter\""
        case .tokens: "(o:create o:token)"
        case .artifacts: "t:artifact"
        case .equipment: "t:equipment"
        case .enchantments: "t:enchantment"
        case .graveyard: "(o:mill or o:\"from your graveyard\")"
        case .sacrifice: "(o:\"sacrifice another\" or o:\"when this creature dies\")"
        case .lifegain: "o:\"you gain\""
        case .spells: "(t:instant or t:sorcery)"
        case .lands: "(o:landfall or o:\"additional land\")"
        case .food: "o:food"
        case .ring: "o:\"the ring tempts you\""
        }
    }

    /// Text on cards that are better with this theme around them.
    var wanted: NSRegularExpression { Self.wants[self]! }
    /// Text on cards that help it along, besides what their type says.
    var given: NSRegularExpression? { Self.gives[self] }

    private static func compile(_ patterns: [Theme: String]) -> [Theme: NSRegularExpression] {
        patterns.mapValues { try! NSRegularExpression(pattern: $0) }
    }

    private static let wants = compile([
        .bigCreatures: #"power [3-7] or greater|greatest power"#,
        .counters: #"with (a |one or more )?\+1/\+1 counter|counters? (is|are|would be) put|proliferate|counters on it"#,
        .tokens: #"creatures you control (get|have|gain)|tokens you control|number of creatures you control|token enters"#,
        .artifacts: #"artifacts? you control|artifact (spell|enters)|affinity for artifacts|metalcraft|number of artifacts"#,
        .equipment: #"equipped creature you control|equipment (you control|card|spell|enters)|becomes equipped|is equipped"#,
        .enchantments: #"enchantments? you control|enchantment (spell|enters|card)|constellation"#,
        .graveyard: #"(from|in) your graveyard|threshold|delirium"#,
        .sacrifice: #"sacrifice (a|an|another|two|one or more|x) (other )?(creature|permanent|token)|creatures? (you control )?dies"#,
        .lifegain: #"(whenever|if) you (would )?gain(ed)? life"#,
        .spells: #"instant (and|or) sorcery|noncreature spell|prowess|magecraft|second spell"#,
        .lands: #"landfall|whenever a land"#,
        .food: #"foods? you control|sacrifice (a|two|three) foods?"#,
        .ring: #"ring-bearer|ring tempts you"#,
    ])
    private static let gives = compile([
        .counters: #"\+1/\+1 counter"#,
        .tokens: #"creates? [^.]*token|\bamass"#,
        .artifacts: #"\b(treasure|clue|food) token"#,
        .graveyard: #"\bmills?\b|flashback|surveil|connive"#,
        .sacrifice: #"when (this creature|this permanent) dies|creates? [^.]*creature token|\bamass"#,
        .lifegain: #"lifelink|you gain [^.]*life"#,
        .lands: #"additional land|search your library for [^.]*land[^.]*onto the battlefield"#,
        .food: #"food token"#,
        .ring: #"ring tempts you"#,
    ])
}

/// What a card does in a deck, worked out from its text.
struct CardProfile: Sendable {
    var roles: Set<CardRole> = []
    var wants: Set<Theme> = []
    var gives: Set<Theme> = []
    /// Creature types on the card.
    var types: Set<String> = []
    /// Capitalized words in its text, some of which are creature types.
    var mentions: Set<String> = []
    var answers: Set<Answer> = []
    /// A creature that's hard to block.
    var isEvasive = false

    private static let evasion = try! NSRegularExpression(pattern: #"(^|\n|, )(flying|menace|trample)\b|can't be blocked"#)

    static func creatureTypes(_ card: DeckCard) -> Set<String> {
        var types: Set<String> = []
        for side in card.typeLine.components(separatedBy: " // ") where side.contains("Creature") {
            let parts = side.components(separatedBy: " — ")
            if parts.count > 1 { types.formUnion(parts[1].split(separator: " ").map(String.init)) }
        }
        return types
    }

    init(_ card: DeckCard) {
        types = Self.creatureTypes(card)
        let type = card.frontType
        if type.contains("Creature"), (card.facts?.power ?? 0) >= 4 { gives.insert(.bigCreatures) }
        if type.contains("Artifact") { gives.insert(.artifacts) }
        if type.contains("Equipment") { gives.insert(.equipment) }
        if type.contains("Enchantment") { gives.insert(.enchantments) }
        if type.contains("Instant") || type.contains("Sorcery") { gives.insert(.spells) }

        // Leave out reminder text, and the card's own name, which may contain a creature type.
        var text = (card.facts?.text ?? "").replacingOccurrences(of: #"\([^)]*\)"#, with: "", options: .regularExpression)
        for name in card.name.components(separatedBy: " // ") {
            text = text.replacingOccurrences(of: name, with: "this creature")
            if let short = name.components(separatedBy: ", ").first { text = text.replacingOccurrences(of: short, with: "this creature") }
        }
        for word in text.split(whereSeparator: { !$0.isLetter && $0 != "-" }) where word.first!.isUppercase {
            mentions.insert(String(word))
            if word.hasSuffix("ves") { mentions.insert(word.dropLast(3) + "f") }
            if word.hasSuffix("ies") { mentions.insert(word.dropLast(3) + "y") }
            if word.hasSuffix("s") { mentions.insert(String(word.dropLast())) }
        }
        let lower = text.lowercased().replacingOccurrences(of: "’", with: "'")
        let range = NSRange(lower.startIndex..., in: lower)
        func has(_ pattern: NSRegularExpression) -> Bool { pattern.firstMatch(in: lower, range: range) != nil }
        guard !card.isLand else { return } // a land that also draws doesn't replace a spell
        isEvasive = type.contains("Creature") && has(Self.evasion)
        roles = Set(CardRole.allCases.filter { $0.patterns.contains(where: has) })
        if roles.contains(.boardWipe) { roles.remove(.removal) }
        answers = Set(Answer.allCases.filter { has($0.pattern) })
        if !type.contains("Creature") { answers.remove(.blocksFlyers) }
        for theme in Theme.allCases {
            if has(theme.wanted) { wants.insert(theme) }
            if let given = theme.given, has(given) { gives.insert(theme) }
        }
    }
}

extension CardProfile {
    /// Reading a card takes a while, and deck help looks at every card many times, so the results are kept.
    static func of(_ card: DeckCard) -> CardProfile { cache.profile(of: card) }

    private static let cache = Cache()

    private final class Cache: @unchecked Sendable {
        /// Everything a profile depends on.
        private struct Key: Hashable { let name: String, type: String, text: String?, power: Int? }
        private let lock = NSLock()
        private var known: [Key: CardProfile] = [:]

        func profile(of card: DeckCard) -> CardProfile {
            let key = Key(name: card.name, type: card.typeLine, text: card.facts?.text, power: card.facts?.power)
            if let profile = lock.withLock({ known[key] }) { return profile }
            let profile = CardProfile(card)
            lock.withLock { known[key] = profile }
            return profile
        }
    }
}
