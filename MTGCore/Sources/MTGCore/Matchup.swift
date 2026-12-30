import Foundation

/// A common kind of opposing deck, and what helps against it.
public enum Threat: String, CaseIterable, Sendable {
    case flying = "Flying creatures", swarm = "Lots of small creatures", giant = "One huge creature"
    case artifacts = "Artifacts and enchantments", fast = "Fast decks", wipes = "Board wipes"

    /// Colors that often play this way.
    public var colors: [CardColor] {
        switch self {
        case .flying: [.white, .blue]
        case .swarm: [.white, .red]
        case .giant: [.green]
        case .artifacts: [.white, .blue]
        case .fast: [.red]
        case .wipes: [.white, .black]
        }
    }

    /// Finds cards that help on Scryfall.
    var search: String {
        switch self {
        case .flying: "(keyword:reach or keyword:flying)"
        case .swarm: "otag:board-wipe"
        case .giant: "(o:\"destroy target creature\" or o:\"exile target creature\" or o:\"destroy target permanent\" or o:\"exile target permanent\")"
        case .artifacts: "(otag:artifact-removal or otag:enchantment-removal)"
        case .fast: "mv<=2 (t:creature or otag:removal)"
        case .wipes: "(otag:draw or otag:recursion)"
        }
    }

    /// Points needed to be OK, and to be strong. Judgement rather than an official number.
    func levels(for format: DeckFormat) -> (ok: Int, strong: Int) {
        switch (self, format) {
        case (.flying, .commander): (10, 18)
        case (.flying, .prerelease): (5, 9)
        case (.flying, _): (6, 12)
        case (.swarm, .commander): (16, 28)
        case (.swarm, .prerelease): (6, 12)
        case (.swarm, _): (10, 20)
        case (.giant, .commander): (5, 10)
        case (.giant, .prerelease): (2, 5)
        case (.giant, _): (4, 8)
        case (.artifacts, .commander): (4, 8)
        case (.artifacts, .prerelease): (1, 3)
        case (.artifacts, _): (2, 5)
        case (.fast, .commander): (18, 30)
        case (.fast, .prerelease): (7, 12)
        case (.fast, _): (14, 22)
        case (.wipes, .commander): (12, 20)
        case (.wipes, .prerelease): (3, 6)
        case (.wipes, _): (6, 12)
        }
    }

    /// The first of these ways in which the card helps: what to call such cards, and how much each counts.
    func help(from card: DeckCard, _ profile: CardProfile) -> (what: String, points: Int)? {
        let isCreature = card.frontType.contains("Creature")
        let isWipe = profile.roles.contains(.boardWipe)
        switch self {
        case .flying:
            if profile.answers.contains(.blocksFlyers) { return ("can block flyers", 1) }
            if profile.answers.contains(.creatures) || isWipe { return ("can remove one", 1) }
        case .swarm:
            if isWipe { return ("board wipe", 4) }
            if isCreature && card.manaValue <= 3 { return ("cheap blocker", 1) }
        case .giant:
            if profile.answers.contains(.anySize) { return ("can deal with any size", 1) }
        case .artifacts:
            if profile.answers.contains(.artifacts) { return ("can remove one", 1) }
        case .fast:
            if card.manaValue <= 2 && !card.isLand { return ("cost 2 or less", 1) }
            if profile.gives.contains(.lifegain) { return ("gain life", 1) }
        case .wipes:
            if profile.roles.contains(.draw) { return ("draw cards", 1) }
            if profile.answers.contains(.comesBack) { return ("survive or bring cards back", 1) }
        }
        return nil
    }
}

/// How a deck does against one kind of opponent.
public struct Matchup: Identifiable, Sendable {
    public enum Status: String, Sendable { case weak = "Weak", ok = "OK", strong = "Strong" }
    public var threat: Threat
    public var status: Status
    /// The cards that help, such as "4 can block flyers, 11 can remove one".
    public var detail: String
    public var id: Threat { threat }
}

/// Things a card can deal with.
enum Answer: CaseIterable {
    case blocksFlyers, creatures, anySize, artifacts, comesBack

    var pattern: NSRegularExpression { Self.patterns[self]! }
    private static let patterns: [Answer: NSRegularExpression] = [
        .blocksFlyers: #"(^|\n|, )(flying|reach)\b"#,
        .creatures: #"(destroy|exile) (up to \w+ )?(other |another )?target (?![^.]*\bcards? (with|from|in)\b)[^.]*(creature|permanent)\b(?! card| spell| or player)"#
            + #"|deals? .{0,50}damage (?!to (a|one or more) (player|opponent))[^.\n]{0,140}(target (?!player|opponent)|any target)|target creature[^.]* gets? [+-]\w+/-(?!0)|\bfights? "#
            + #"|return (up to \w+ )?(other )?target [^.]*(creature|permanent)[^.]*owner|target creature's owner puts"#
            + #"|(target|each|that) (player|opponent) sacrifices|enchanted (creature|permanent) (can't (attack|block)|gets [+-]\w+/-(?!0)|loses all abilities)"#,
        .anySize: #"(destroy|exile) (up to \w+ )?(other |another )?target (?![^.]*\bcards? (with|from|in)\b)[^.]*(creature|permanent)\b(?! card| spell)(?![^.]*((power|toughness|mana value) \w+ or less|with flying|with power \d))"#
            + #"|return (up to \w+ )?(other )?target [^.]*(creature|permanent)[^.]*owner|target creature's owner puts"#
            + #"|(target|each) (player|opponent) sacrifices|enchanted (creature|permanent) (can't attack|loses all abilities)"#
            + #"|(destroy|exile) (all|each) (other )?(nonland )?(creatures|permanents)"#,
        .artifacts: #"(destroy|exile) (up to \w+ )?(other |another )?target (?![^.]*\bcards? (with|from|in)\b)[^.]*(artifact|enchantment|permanent)\b(?! card| spell)"#
            + #"|(destroy|exile) all [^.]*(artifacts|enchantments|nonland permanents)"#,
        .comesBack: #"return [^.]*from your graveyard to|return (this creature|it) to the battlefield|indestructible"#,
    ].mapValues { try! NSRegularExpression(pattern: $0) }
}

/// What to look for when suggesting cards.
public enum CardNeed: Hashable, Sendable {
    case role(CardRole), against(Threat)

    /// Such as "Removal" or "Against flying creatures".
    public var label: String {
        switch self {
        case .role(let role): role.rawValue
        case .against(let threat): "Against \(threat.rawValue.lowercased())"
        }
    }

    func isMet(by card: DeckCard, _ profile: CardProfile) -> Bool {
        switch self {
        case .role(let role): profile.roles.contains(role)
        case .against(let threat): threat.help(from: card, profile) != nil
        }
    }

    var search: String {
        switch self {
        case .role(let role): "otag:\(role.tag)"
        case .against(let threat): threat.search
        }
    }
}

extension DeckHelper {
    /// How the deck does against common kinds of decks, going by the cards it has against them.
    public var matchups: [Matchup] {
        let cards = deck.cards.map { ($0, CardProfile.of($0)) }
        return Threat.allCases.map { threat in
            var counts: [(what: String, count: Int)] = []
            var points = 0
            for (card, profile) in cards {
                guard let help = threat.help(from: card, profile) else { continue }
                points += help.points * card.quantity
                if let index = counts.firstIndex(where: { $0.what == help.what }) {
                    counts[index].count += card.quantity
                } else {
                    counts.append((help.what, card.quantity))
                }
            }
            let levels = threat.levels(for: deck.format)
            let parts = counts.sorted { ($1.count, $0.what) < ($0.count, $1.what) }.map { part in
                ["board wipe", "cheap blocker"].contains(part.what) && part.count != 1 ? "\(part.count) \(part.what)s" : "\(part.count) \(part.what)"
            }
            return Matchup(threat: threat, status: points >= levels.strong ? .strong : points >= levels.ok ? .ok : .weak,
                           detail: parts.isEmpty ? "None of your cards help." : parts.joined(separator: ", "))
        }
    }

    /// What suggestions look for when the deck is built around this card. `known` has cards to recognize creature types from.
    public static func interests(of card: DeckCard, known: [DeckCard]) -> [String] {
        let profile = CardProfile.of(card)
        let types = known.reduce(into: Set<String>()) { $0.formUnion(CardProfile.creatureTypes($1)) }
        return profile.wants.map(\.label).sorted()
            + profile.mentions.intersection(types).union(profile.types).subtracting(["Human"]).sorted().map { "\($0) cards" }
    }
}
