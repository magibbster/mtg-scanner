import Foundation

/// How a deck compares with what usually works.
public struct BalanceItem: Identifiable, Sendable {
    public enum Status: Sendable { case low, good, high }
    public var name: String
    public var count: Int
    /// The usual number, such as 10...16.
    public var range: ClosedRange<Int>
    /// Why it matters.
    public var advice: String
    public var role: CardRole?
    public var id: String { name }
    public var status: Status { count < range.lowerBound ? .low : count > range.upperBound ? .high : .good }
}

public struct Suggestion: Identifiable, Sendable {
    /// With the number of copies to add.
    public var card: DeckCard
    /// The most important first.
    public var reasons: [String]
    public var id: String { card.name }

    public init(card: DeckCard, reasons: [String]) {
        self.card = card
        self.reasons = reasons
    }
}

/// A card to take out of a deck, and a better one to put in.
public struct Swap: Identifiable, Sendable {
    public var out: DeckCard, card: DeckCard
    public var copies: Int
    public var outReason: String
    public var reasons: [String]
    public var isOwned: Bool
    public var id: String { "\(out.name) > \(card.name)" }
}

/// Finds what a deck lacks, and cards that fit.
///
/// The numbers are the community's usual advice: for Commander, about 10 cards each for mana, card draw and
/// removal, 3 board wipes and 37 lands; for 60 cards, about 24 lands, with cheap cards in the majority; for a
/// prerelease, 17 lands, about 16 creatures, and as much removal as possible.
public struct DeckHelper: Sendable {
    public private(set) var deck: Deck { didSet { (room, colors) = (deck.format.size - deck.recommendedLands, deck.colors) } }
    /// How many cards fit besides lands. Kept, because scoring asks for it thousands of times.
    private var room: Int
    private var colors: Set<String>
    private let isCommander: Bool
    /// A prerelease deck.
    private let isLimited: Bool
    /// The commander, and other cards the deck is built around.
    private let leaders: [(name: String, profile: CardProfile)]
    /// The deck so far.
    private var tally = Tally()

    private struct Tally: Sendable {
        var spells = 0, creatures = 0
        var roles: [CardRole: Int] = [:]
        var wants: [Theme: Int] = [:], gives: [Theme: Int] = [:]
        var types: [String: Int] = [:], mentions: [String: Int] = [:]
        var costs = [Int](repeating: 0, count: 7)
        /// Points against each kind of deck.
        var help: [Threat: Int] = [:]

        mutating func add(_ card: DeckCard, _ profile: CardProfile, copies: Int) {
            for threat in Threat.allCases {
                if let points = threat.help(from: card, profile)?.points { help[threat, default: 0] += points * copies }
            }
            guard !card.isLand else { return }
            spells += copies
            if card.frontType.contains("Creature") { creatures += copies }
            for role in profile.roles { roles[role, default: 0] += copies }
            for theme in profile.wants { wants[theme, default: 0] += copies }
            for theme in profile.gives { gives[theme, default: 0] += copies }
            for type in profile.types { types[type, default: 0] += copies }
            for word in profile.mentions { mentions[word, default: 0] += copies }
            costs[DeckHelper.bucket(card)] += copies
        }
    }

    public init(_ deck: Deck) {
        self.deck = deck
        room = deck.format.size - deck.recommendedLands
        colors = deck.colors
        isCommander = deck.format == .commander
        isLimited = deck.format == .prerelease
        leaders = deck.cards.filter { deck.isFocus($0.name) }.map { ($0.name, CardProfile.of($0)) }
        for card in deck.cards { tally.add(card, CardProfile.of(card), copies: card.quantity) }
    }

    static func bucket(_ card: DeckCard) -> Int { min(6, max(0, Int(card.manaValue))) }

    // MARK: Balance

    /// The usual number of cards for a job. Nil if this kind of deck doesn't need any.
    private func range(_ role: CardRole) -> ClosedRange<Int>? {
        switch role {
        case .ramp: isCommander ? 10...15 : nil
        case .draw: isCommander ? 10...20 : isLimited ? 2...7 : 4...14
        case .removal: isCommander ? 10...18 : isLimited ? 4...10 : 6...14
        case .boardWipe: isCommander ? 2...5 : nil
        case .protection: isCommander ? 3...10 : nil
        }
    }
    private var creatureRange: ClosedRange<Int> { isCommander ? 20...40 : isLimited ? 14...18 : 12...28 }

    private var cheapRange: ClosedRange<Int> { isCommander ? 15...50 : isLimited ? 6...14 : 14...36 }

    public var balance: [BalanceItem] {
        let lands = deck.recommendedLands
        var items = [BalanceItem(name: "Lands", count: deck.landCount, range: isLimited ? 16...18 : (lands - 2)...(lands + 2),
                                 advice: "Too few and you can't cast your cards. Too many and you run out of things to do.")]
        for role in CardRole.allCases {
            guard let range = range(role) else { continue }
            let advice = switch role {
            case .ramp: "Cards that make mana or find lands, so you can play bigger cards sooner."
            case .draw: "Without new cards, you run out of plays after a few turns."
            case .removal: "Answers to your opponents' best cards."
            case .boardWipe: "They clear every creature at once, for when you fall behind."
            case .protection: "They keep your commander and best creatures safe."
            }
            items.append(BalanceItem(name: role.rawValue, count: tally.roles[role] ?? 0, range: range, advice: advice, role: role))
        }
        items.append(BalanceItem(name: "Creatures", count: tally.creatures, range: creatureRange,
                                 advice: "They attack, and protect you from attacks. Some decks do well with fewer."))
        items.append(BalanceItem(name: "Cheap cards", count: tally.costs[0...2].reduce(0, +), range: cheapRange,
                                 advice: "Cards that cost 2 or less give you something to do in the first turns."))
        return items
    }

    /// Number of cards costing 0, 1, 2, 3, 4, 5, and 6 or more, without lands.
    public var curve: [Int] { tally.costs }

    public var averageCost: Double {
        let spells = deck.cards.filter { !$0.isLand }
        let count = spells.reduce(0) { $0 + $1.quantity }
        return count == 0 ? 0 : spells.reduce(0) { $0 + $1.manaValue * Double($1.quantity) } / Double(count)
    }

    /// Other advice that applies to this deck.
    public var tips: [String] {
        var tips: [String] = []
        if tally.spells >= 15 && averageCost > (isCommander ? 3.6 : 3.2) {
            tips.append("Your cards are expensive on average. Swap some that cost 5 or more for cheaper ones.")
        }
        if !isCommander {
            if deck.colors.count > 2 { tips.append("One or two colors is easier. With more, you'll often have the wrong lands.") }
            let names = deck.cards.filter { !$0.isLand }.count
            if tally.spells >= 30 && names * 2 > tally.spells {
                tips.append("Use 3 or 4 copies of your best cards if you have them. You'll draw them more often.")
            }
        }
        let strong = deck.cards.filter { $0.facts?.isGameChanger == true }.map(\.name)
        if isCommander && !strong.isEmpty {
            tips.append("On the official Game Changers list: \(strong.formatted()). Tell your group before you play. "
                + (strong.count > 3 ? "More than three puts the deck in bracket 4 or higher." : "Up to three is fine in bracket 3."))
        }
        return tips
    }

    // MARK: Suggestions

    private struct Candidate {
        let card: DeckCard, profile: CardProfile
        /// The kinds of decks it helps against.
        let threats: [Threat]

        init(_ card: DeckCard) {
            let profile = CardProfile.of(card)
            self.card = card
            self.profile = profile
            threats = Threat.allCases.filter { $0.help(from: card, profile) != nil }
        }
    }

    /// Measures the deck, along with the cards that could go in it. The deck's own cards come first.
    /// `keeping` has cards that must stay.
    private func strength(with new: [Candidate], keeping: Deck? = nil) -> DeckStrength {
        let mine = deck.cards.map(Candidate.init), names = Set(deck.cards.map(\.name))
        let more = Dictionary(new.map { ($0.card.name, available($0.card)) }, uniquingKeysWith: max)
        let cards = mine.map { item in
            let count = item.card.quantity
            let stays = item.card.isLand || item.card.facts == nil || deck.isFocus(item.card.name) || deck.keptNames?.contains(item.card.name) == true
            return (card: item.card, profile: item.profile, quality: quality(item), count: count,
                    most: count + max(0, more[item.card.name] ?? 0), fewest: stays ? count : min(count, keeping?.quantity(of: item.card.name) ?? 0))
        } + new.filter { !names.contains($0.card.name) }.map { item in
            (card: item.card, profile: item.profile, quality: quality(item), count: 0, most: available(item.card), fewest: 0)
        }
        return DeckStrength(cards: cards, format: deck.format, roles: CardRole.allCases.map(range), creatures: creatureRange,
                            cheap: cheapRange, wanted: (0...6).map(wantedCards))
    }

    /// How good a card is in this deck, whatever the other cards are.
    private func quality(_ candidate: Candidate) -> Double {
        let card = candidate.card, profile = candidate.profile
        guard !card.isLand else { return 0 }
        var points = min(teamwork(candidate).reduce(0) { $0 + $1.points }, 5)
        if let rank = card.facts?.popularity { points += (isCommander ? 1.5 : 0.8) * max(0, 1 - log10(Double(max(rank, 1))) / 4.5) }
        if isLimited && profile.isEvasive { points += 0.7 }
        if isMinor(candidate) { points -= 1.5 }
        // Several symbols of one color are hard to pay with lands of many colors.
        let symbols = card.manaSymbols.filter { $0.count == 1 }.flatMap { $0 }
        let most = Dictionary(grouping: symbols) { $0 }.values.map(\.count).max() ?? 0
        points -= 0.25 * Double(max(0, most - 1) * max(0, colors.count - 1))
        return points
    }

    /// What the card shares with the commander and other cards the deck is built around.
    private func teamwork(_ candidate: Candidate) -> [(name: String, points: Double, shared: [String])] {
        leaders.filter { $0.name != candidate.card.name }.compactMap { name, leader in
            let profile = candidate.profile
            var shared = leader.wants.intersection(profile.gives).union(leader.gives.intersection(profile.wants)).map(\.label)
            shared += leader.mentions.intersection(profile.types).union(profile.mentions.intersection(leader.types)).map { "\($0) cards" }
            return shared.isEmpty ? nil : (name, min(2 * Double(shared.count), 3.5), shared.sorted())
        }
    }

    /// Cards to add, best first. `cards` have the number the user has in `quantity`,
    /// including copies already in the deck.
    /// With a need, only cards that meet it.
    public func suggestions(from cards: [DeckCard], need: CardNeed? = nil, limit: Int = 30) -> [Suggestion] {
        let found = candidates(cards).filter { need?.isMet(by: $0.card, $0.profile) ?? true }
        let strength = strength(with: found)
        let indexes = Dictionary(uniqueKeysWithValues: strength.entries.enumerated().map { ($0.element.card.name, $0.offset) })
        return found.enumerated().map { (order: $0.offset, points: strength.gain(adding: indexes[$0.element.card.name]!), item: $0.element) }
            // Equally good cards stay in the order given.
            .sorted { ($1.points, $0.order) < ($0.points, $1.order) }
            .prefix(limit)
            .map { _, _, item in
                var card = item.card
                card.quantity = copies(card)
                return Suggestion(card: card, reasons: Array(reasons(for: item).prefix(2)))
            }
    }

    /// The strongest deck there is with these cards, keeping the ones it has: cards are added until there are enough
    /// besides the lands, and then exchanged as long as that helps.
    public func filled(from cards: [DeckCard]) -> Deck {
        var deck = deck
        // As many copies as possible of the cards it's built around.
        for card in cards where deck.focusNames?.contains(card.name) == true && available(card) > 0 {
            let spells = deck.cards.filter { !$0.isLand }.reduce(0) { $0 + $1.quantity }
            deck.add(card, copies: min(available(card), max(0, deck.format.size - deck.recommendedLands - spells)))
        }
        // Lands that make several of the deck's colors, before the basics are worked out.
        let colors = deck.colors
        if colors.count > 1 {
            let lands = cards.filter { $0.isLand && !$0.isBasic && $0.facts != nil && deck.allows($0) && $0.makesSeveral(of: colors) }
            var room = (isCommander ? 15 : 8) - deck.cards.filter(\.isLand).reduce(0) { $0 + $1.quantity }
            for land in lands where room > 0 {
                let count = min(room, available(land))
                deck.add(land, copies: count)
                room -= max(0, count)
            }
        }

        let kept = deck
        /// One round: add or take out cards until there are as many as there should be, and exchange those that can be better.
        func round(target: Int) {
            let helper = DeckHelper(deck)
            var strength = helper.strength(with: helper.candidates(cards), keeping: kept)
            var spells = deck.cards.filter { !$0.isLand }.reduce(0) { $0 + $1.quantity }
            while spells < target, let index = strength.bestAddition() { strength.add(index, 1); spells += 1 }
            while spells > target, let index = strength.bestRemoval() { strength.add(index, -1); spells -= 1 }
            strength.improve()
            for (entry, count) in zip(strength.entries, strength.counts) {
                let old = deck.quantity(of: entry.card.name)
                if old == 0 { deck.add(entry.card, copies: count) } else { deck.setQuantity(count, of: entry.card.name) }
            }
        }
        // The cards chosen change how many lands and how many cards of each cost suit the deck, so this takes a few rounds.
        for _ in 0..<5 {
            let before = deck
            round(target: deck.format.size - deck.recommendedLands)
            if deck == before { break }
        }
        // If the two keep changing each other, settle on a number of lands. Two more or less than recommended is still fine.
        let target = deck.format.size - deck.recommendedLands
        for _ in 0..<5 {
            let before = deck
            round(target: target)
            if deck == before { break }
        }
        return deck
    }

    private func candidates(_ cards: [DeckCard]) -> [Candidate] {
        cards.filter { !$0.isLand && $0.facts != nil && deck.allows($0, colors: colors) && available($0) > 0 }
            .map(Candidate.init)
    }

    /// Copies that could still be added.
    private func available(_ card: DeckCard) -> Int {
        min(card.quantity, deck.copyLimit(of: card)) - deck.quantity(of: card.name)
    }

    private func copies(_ card: DeckCard) -> Int {
        let most = isLimited ? available(card) : card.manaValue >= 5 || card.typeLine.contains("Legendary") ? 2 : 4
        return max(1, min(most, available(card)))
    }

    // MARK: Swaps

    /// How much stronger a swap has to make the deck. Smaller differences are a matter of taste.
    private static let clearlyBetter = 0.75

    /// Swaps that clearly improve the deck, best first. Each takes the ones before it into account, and none leaves the
    /// deck short of something it had enough of.
    /// `cards` have the number the user has in `quantity`; `toBuy` are cards they don't have.
    public func swaps(from cards: [DeckCard], toBuy: [DeckCard] = [], limit: Int = 10) -> [Swap] {
        let names = Set(cards.map(\.name))
        let pool = candidates(cards) + candidates(toBuy.filter { !names.contains($0.name) })
        let items = Dictionary((deck.cards.map(Candidate.init) + pool).map { ($0.card.name, $0) }, uniquingKeysWith: { first, _ in first })
        var strength = strength(with: pool), helper = self
        var used = Set<Int>()
        var swaps: [Swap] = []
        while swaps.count < limit {
            let now = strength.value, before = strength
            var best: (gain: Double, out: Int, new: Int, copies: Int)?
            for out in strength.entries.indices where !used.contains(out) && strength.counts[out] > strength.entries[out].fewest {
                for new in strength.entries.indices where new != out && !used.contains(new) {
                    let entry = strength.entries[new]
                    let most = min(strength.counts[out] - strength.entries[out].fewest, entry.most - strength.counts[new])
                    // One copy, or as many as possible.
                    for copies in most > 1 ? [1, most] : [1] where copies <= most {
                        strength.add(out, -copies)
                        strength.add(new, copies)
                        // Between equals, a card the user has is better.
                        let gain = strength.value - now - (names.contains(entry.card.name) ? 0 : 0.5 * Double(copies))
                        if gain >= Self.clearlyBetter, gain > best?.gain ?? 0, strength.keepsWhatIsGood(in: before) { best = (gain, out, new, copies) }
                        strength.add(new, -copies)
                        strength.add(out, copies)
                    }
                }
            }
            guard let best else { break }
            used.formUnion([best.out, best.new])
            strength.add(best.out, -best.copies)
            strength.add(best.new, best.copies)
            let out = items[strength.entries[best.out].card.name]!, new = items[strength.entries[best.new].card.name]!
            swaps.append(Swap(out: out.card, card: new.card, copies: best.copies, outReason: helper.weakness(of: out) ?? "Does less for this deck than the card below",
                              reasons: helper.strengths(of: new, replacing: out), isOwned: names.contains(new.card.name)))
            helper = helper.changed(out, -best.copies).changed(new, best.copies)
        }
        return swaps
    }

    /// Cards to take out for one copy of this card, starting with the one that leaves the strongest deck.
    public func replacements(for card: DeckCard, isOwned: Bool, limit: Int = 5) -> [Swap] {
        var card = card
        card.quantity = max(card.quantity, deck.quantity(of: card.name) + 1)
        let new = Candidate(card)
        let strength = strength(with: [new])
        guard let index = strength.entries.firstIndex(where: { $0.card.name == card.name }) else { return [] }
        let ranked = strength.entries.indices.filter { $0 != index && strength.counts[$0] > strength.entries[$0].fewest }.map { out in
            var changed = strength
            changed.add(out, -1)
            changed.add(index, 1)
            return (out: Candidate(strength.entries[out].card), value: changed.value, isSafe: changed.keepsWhatIsGood(in: strength))
        }
        let safe = ranked.filter(\.isSafe)
        return (safe.isEmpty ? ranked : safe).sorted { ($1.value, $0.out.card.name) < ($0.value, $1.out.card.name) }.prefix(limit).map {
            Swap(out: $0.out.card, card: card, copies: 1, outReason: weakness(of: $0.out) ?? "One of the cards the deck would miss least",
                 reasons: strengths(of: new, replacing: $0.out), isOwned: isOwned)
        }
    }

    /// Something the deck still lacks.
    public struct Gap: Hashable, Sendable {
        public var need: CardNeed
        /// Whether the user has cards for it that aren't in the deck. Using them would cost the deck more than it gains.
        public var hasCards: Bool
    }

    /// Jobs the deck is low on and decks it's weak against that these swaps don't help with.
    public func gaps(after swaps: [Swap], cards: [DeckCard]) -> [Gap] {
        let added = swaps.map { Candidate($0.card) }, unused = candidates(cards)
        let low = balance.filter { $0.status == .low }.compactMap(\.role).map { CardNeed.role($0) }
        return (low + Threat.allCases.filter { shortage($0) > 0 }.map { .against($0) })
            .filter { need in !added.contains { need.isMet(by: $0.card, $0.profile) } }
            .map { need in Gap(need: need, hasCards: unused.contains { need.isMet(by: $0.card, $0.profile) }) }
    }

    /// How far the deck is from being OK against this, from 0 to 1.
    private func shortage(_ threat: Threat) -> Double {
        let ok = threat.levels(for: deck.format).ok
        return Double(max(0, ok - (tally.help[threat] ?? 0))) / Double(ok)
    }

    /// The deck with copies of a card added, or taken out if negative.
    private func changed(_ candidate: Candidate, _ copies: Int) -> DeckHelper {
        var helper = self
        if copies > 0 {
            helper.deck.add(candidate.card, copies: copies)
        } else {
            helper.deck.setQuantity(deck.quantity(of: candidate.card.name) + copies, of: candidate.card.name)
        }
        helper.tally.add(candidate.card, candidate.profile, copies: copies)
        return helper
    }

    /// An instant or sorcery that does none of the main jobs, such as making a creature bigger for a turn.
    private func isMinor(_ candidate: Candidate) -> Bool {
        DeckSection(candidate.card) == .spells && candidate.profile.roles.isEmpty && !candidate.profile.gives.contains(.tokens)
    }

    /// Something the card depends on that few other cards in the deck provide. Leaves out what every deck has, such as a graveyard.
    private func unmet(_ candidate: Candidate) -> (theme: Theme, count: Int)? {
        // Removal works on its own, even if it's better with something.
        guard candidate.profile.roles.isDisjoint(with: [.removal, .boardWipe]) else { return nil }
        let enough = isCommander ? 6 : isLimited ? 3 : 8
        return Theme.allCases.filter { DeckStrength.essential.contains($0) && candidate.profile.wants.contains($0) && !candidate.profile.gives.contains($0) }
            .map { ($0, tally.gives[$0] ?? 0) }.filter { $0.1 < enough }.min { $0.1 < $1.1 }
    }

    /// Why a card can go, if there's a clear reason. Called on the deck that still has it.
    private func weakness(of out: Candidate) -> String? {
        if let (theme, count) = changed(out, -1).unmet(out) {
            return "Works best with \(theme.label), and the deck has \(count == 0 ? "none" : "only \(count)")"
        }
        for role in CardRole.allCases where out.profile.roles.contains(role) {
            if let range = range(role), let count = tally.roles[role], count > range.upperBound {
                return "\(role.rawValue): you have \(count), more than the usual \(range.upperBound)"
            }
        }
        let bucket = Self.bucket(out.card)
        if Double(tally.costs[bucket]) > wantedCards(at: bucket) + 1 {
            return "You have \(tally.costs[bucket]) cards that cost \(bucket)\(bucket == 6 ? " or more" : ""), more than usual"
        }
        if out.card.frontType.contains("Creature"), tally.creatures > creatureRange.upperBound { return "You have plenty of creatures" }
        if isMinor(out) { return "Only has a small effect" }
        if !out.profile.roles.contains(where: { range($0) != nil }) { return "Doesn't do one of the main jobs, such as card draw or removal" }
        return nil
    }

    /// Why a card should go in. Called on the deck as it is now.
    private func strengths(of new: Candidate, replacing out: Candidate) -> [String] {
        let shared = CardRole.allCases.first { new.profile.roles.contains($0) && out.profile.roles.contains($0) && range($0) != nil }
        var reasons = Array(reasons(for: new).filter { $0 != Self.plain }.prefix(2))
        if reasons.count < 2, let shared, !reasons.contains(where: { $0.hasPrefix(shared.rawValue) }) {
            reasons.append("Does the same job (\(shared.rawValue.lowercased()))" + (new.card.manaValue < out.card.manaValue ? " and costs less" : ""))
        }
        if let threat = new.threats.filter({ !out.threats.contains($0) && shortage($0) > 0 }).max(by: { shortage($0) < shortage($1) }) {
            reasons.append("Helps against \(threat.rawValue.lowercased()), where you're weak")
        }
        return reasons.isEmpty ? ["Fits the deck better overall"] : reasons
    }

    private static let plain = "Fits your deck's colors"

    /// The usual number of cards at this cost.
    private func wantedCards(at bucket: Int) -> Double {
        let ideal = isCommander ? [0.02, 0.12, 0.24, 0.23, 0.17, 0.12, 0.10]
            : isLimited ? [0.0, 0.10, 0.28, 0.26, 0.17, 0.11, 0.08] : [0.0, 0.22, 0.30, 0.22, 0.14, 0.08, 0.04]
        return max(ideal[bucket] * Double(room), 1)
    }

    /// Why a card is worth adding, the most important first.
    private func reasons(for candidate: Candidate) -> [String] {
        let card = candidate.card, profile = candidate.profile
        var reasons: [(Double, String)] = []
        for role in CardRole.allCases where profile.roles.contains(role) {
            let have = tally.roles[role] ?? 0
            guard let range = range(role), have < range.lowerBound else { continue }
            reasons.append((1.2 + 2.3 * Double(range.lowerBound - have) / Double(range.lowerBound), "\(role.rawValue): you have \(have) of about \(range.lowerBound)"))
        }
        if deck.isFocus(card.name) { reasons.append((4, "You're building the deck around it")) }
        for (name, points, shared) in teamwork(candidate) {
            reasons.append((points + 0.5, "Works with \(name): \(shared.prefix(2).formatted())"))
        }
        let helped = profile.gives.map { ($0, tally.wants[$0] ?? 0) } + profile.wants.map { ($0, tally.gives[$0] ?? 0) }
        if let (theme, count) = helped.max(by: { ($0.1, $0.0.label) < ($1.1, $1.0.label) }), count >= 3 {
            reasons.append((min(1.5, 0.2 * Double(count)), "Goes with \(count) of your cards: \(theme.label)"))
        }
        // Cards that name its type, or that have a type it names.
        let kin = profile.types.subtracting(["Human"]).map { ($0, tally.mentions[$0] ?? 0) } + profile.mentions.map { ($0, tally.types[$0] ?? 0) }
        if let (type, count) = kin.max(by: { ($0.1, $0.0) < ($1.1, $1.0) }), count >= 2 {
            reasons.append((min(1.4, 0.3 * Double(count)), "Goes with \(count) of your cards: \(type)"))
        }
        let bucket = Self.bucket(card)
        if tally.spells >= 15, Double(tally.costs[bucket]) < wantedCards(at: bucket) * 0.6, bucket < 6 { reasons.append((0.7, "Fills a gap at cost \(bucket)")) }
        if card.frontType.contains("Creature"), tally.creatures < creatureRange.lowerBound { reasons.append((0.5, "Your deck needs more creatures")) }
        if isCommander, let rank = card.facts?.popularity, rank <= 1500 { reasons.append((0.6, "Popular with Commander players")) }
        if isLimited && profile.isEvasive { reasons.append((0.6, "Hard to block")) }
        if !isCommander && !isLimited && copies(card) >= 3 { reasons.append((0.4, "You can add \(copies(card)) copies")) }
        return reasons.isEmpty ? [Self.plain] : reasons.sorted { $0.0 > $1.0 }.map(\.1)
    }

    /// Two colors to build a deck with, and the cards there are for it.
    public struct ColorOption: Identifiable, Sendable {
        public var colors: [CardColor]
        public var cards: Int, creatures: Int, removal: Int
        public var id: [CardColor] { colors }
        fileprivate var points: Double
    }

    /// Pairs of colors, best first. For a prerelease, the quality of the best 23 cards decides; otherwise, how many there are.
    public static func colorOptions(for format: DeckFormat, in cards: [DeckCard]) -> [ColorOption] {
        let usable = cards.filter { !$0.isLand && $0.isLegal(in: format) == true }.map { card -> (card: DeckCard, count: Int, profile: CardProfile) in
            (card, min(card.quantity, format.copyLimit), CardProfile.of(card))
        }
        var options: [ColorOption] = []
        for (index, first) in CardColor.allCases.enumerated() {
            for second in CardColor.allCases.dropFirst(index + 1) {
                let pair = [first, second], letters = Set(pair.map(\.rawValue))
                let fitting = usable.filter { $0.card.canBeCast(with: letters) }
                func total(_ matches: (DeckCard, CardProfile) -> Bool) -> Int {
                    fitting.reduce(0) { $0 + (matches($1.card, $1.profile) ? $1.count : 0) }
                }
                let count = total { _, _ in true }
                let values = fitting.flatMap { Array(repeating: value($0.card, $0.profile), count: $0.count) }
                options.append(ColorOption(
                    colors: pair, cards: count, creatures: total { card, _ in card.frontType.contains("Creature") },
                    removal: total { _, profile in !profile.roles.isDisjoint(with: [.removal, .boardWipe]) },
                    points: format == .prerelease ? values.sorted(by: >).prefix(23).reduce(0, +) : Double(count)))
            }
        }
        return options.filter { $0.cards > 0 }.sorted { ($0.points, $0.cards) > ($1.points, $1.cards) }
    }

    /// Roughly how good a card is in a prerelease, where creatures and removal win most games.
    private static func value(_ card: DeckCard, _ profile: CardProfile) -> Double {
        var value = card.frontType.contains("Creature") ? 1.0 : 0.5
        if !profile.roles.isDisjoint(with: [.removal, .boardWipe]) { value += 1.2 }
        if profile.roles.contains(.draw) { value += 0.4 }
        if profile.isEvasive { value += 0.4 }
        if profile.gives.contains(.bigCreatures) { value += 0.2 }
        return value
    }

    /// Scryfall searches for cards the deck could use: what it lacks most, and what its commander likes.
    func searches(need: CardNeed?) -> [String] {
        if let need { return [need.search] }
        let lacking = balance.filter { $0.role != nil && $0.status == .low }
            .sorted { Double($0.count) / Double($0.range.lowerBound) < Double($1.count) / Double($1.range.lowerBound) }
            .prefix(2).map { "otag:\($0.role!.tag)" }
        // Words in the commander's text that are really creature types, which its own types and the deck's confirm.
        let types = Set(leaders.flatMap { _, leader in leader.mentions.filter { leader.types.contains($0) || tally.types[$0] != nil } })
        let themes = !leaders.isEmpty ? Set(leaders.flatMap(\.profile.wants)).map(\.search)
            : tally.wants.filter { $0.value >= 4 }.max { $0.value < $1.value }.map { [$0.key.search] } ?? []
        let likes = (types.map { "t:\($0.lowercased())" } + themes).sorted()
        return lacking + (likes.isEmpty ? (lacking.isEmpty ? ["t:creature"] : []) : ["(\(likes.joined(separator: " or ")))"])
    }
}
