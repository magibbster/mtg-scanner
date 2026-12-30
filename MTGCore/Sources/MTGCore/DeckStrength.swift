import Foundation

/// How strong a deck is, as one number, so that filling a deck, swapping cards and ranking suggestions all agree.
///
/// It counts cards for each job, answers to each kind of opposing deck, creatures, the spread of costs, how well
/// the cards work together, and how good each card is by itself. The first cards that fill a need are worth the
/// most, and too many of one kind counts against the deck.
struct DeckStrength {
    struct Entry {
        let card: DeckCard
        /// How good the card is in this deck, whatever the other cards are.
        let quality: Double
        /// The most copies the deck may have, and the fewest.
        let most: Int, fewest: Int
    }

    /// Something to have a certain number of, such as removal or cards that cost 2.
    private struct Goal {
        /// What each number of cards is worth.
        var worth: [Double]
        /// Fewer than this is a shortage.
        var floor = 0
        var count = 0

        /// Adds up the worth of each further card.
        init(floor: Int = 0, _ step: (Int) -> Double) {
            self.floor = floor
            var total = 0.0
            // The card that ends a shortage counts for more.
            worth = [0] + (0..<150).map { total += step($0) + ($0 == floor - 1 ? 1.5 : 0); return total }
        }

        init(_ range: ClosedRange<Int>, first: Double, last: Double, excess: Double) {
            let low = range.lowerBound
            self.init(floor: low) { $0 < low ? last + (first - last) * Double(low - $0) / Double(low) : $0 >= range.upperBound ? -excess : 0 }
        }
    }

    /// Cards that are better with something, and cards that provide it.
    private struct Pairing {
        var wants = 0, needs = 0, gives = 0

        /// - Parameters:
        ///   - enough: How many it takes before a card that depends on them is good.
        ///   - plenty: How many it takes for the full effect.
        func value(_ enough: Double, _ plenty: Double) -> Double {
            let gives = Double(gives)
            return 1.5 * Double(wants) * min(1, gives / plenty) - 2 * Double(needs) * max(0, 1 - gives / enough)
        }
    }

    /// How a copy of a card changes the numbers.
    private struct Effect {
        var goals: [(index: Int, amount: Int)] = []
        var pairings: [(index: Int, change: Pairing)] = []
        /// The worth of each number of copies by themselves.
        var copies: [Double]
    }

    private(set) var entries: [Entry] = []
    private(set) var counts: [Int] = []
    private(set) var value = 0.0
    private var effects: [Effect] = []
    private var goals: [Goal]
    private var pairings: [Pairing]
    private let enough: Double, plenty: Double

    /// Themes a card is poor without, unlike the graveyard, which every deck has.
    static let essential: Set<Theme> = [.bigCreatures, .artifacts, .equipment, .enchantments, .lifegain, .spells, .food]

    /// - Parameters:
    ///   - cards: Every card to consider, with its quality and the number of copies in the deck, and the most and fewest allowed.
    ///   - roles: The usual number of cards for each job. Nil if this kind of deck doesn't need any.
    ///   - wanted: The usual number of cards at each cost.
    init(cards: [(card: DeckCard, profile: CardProfile, quality: Double, count: Int, most: Int, fewest: Int)], format: DeckFormat,
         roles: [ClosedRange<Int>?], creatures: ClosedRange<Int>, cheap: ClosedRange<Int>, wanted: [Double]) {
        enough = format == .commander ? 6 : format == .prerelease ? 3 : 8
        plenty = format == .commander ? 14 : format == .prerelease ? 6 : 12

        goals = roles.map { $0.map { Goal($0, first: 3.5, last: 1.2, excess: 1.5) } ?? Goal { _ in 0 } }
        let firstThreat = goals.count
        goals += Threat.allCases.map { threat in
            let level = threat.levels(for: format)
            // The fewer cards it takes to be all right, the more each is worth.
            let each = min(2.4, 9 / Double(level.ok))
            return Goal(floor: level.ok) {
                $0 < level.ok ? each * (0.7 + 0.6 * Double(level.ok - $0) / Double(level.ok)) : $0 < level.strong ? 0.08 * each : 0
            }
        }
        let firstCost = goals.count
        goals += wanted.map { want in
            Goal { let have = Double($0); return have < want ? (want - have) / want : -min(2.5, 1 + 3 * (have - want) / want) }
        }
        let creatureGoal = goals.count, cheapGoal = goals.count + 1
        goals += [Goal(creatures, first: 1.2, last: 1.2, excess: 2), Goal(cheap, first: 1, last: 1, excess: 1)]

        // Words that are really creature types: those on the cards considered.
        let types = cards.reduce(into: Set<String>()) { $0.formUnion($1.profile.types) }.subtracting(["Human"]).sorted()
        pairings = Array(repeating: Pairing(), count: Theme.allCases.count + types.count)

        for (card, profile, quality, count, most, fewest) in cards {
            let isLegendary = card.typeLine.contains("Legendary"), copiesMatter = format == .standard || format == .casual
            // Several copies make a deck more reliable, but only one of a legendary card can be in play.
            var effect = Effect(copies: (0...min(most, 100)).map { copies in
                let extra = Double(max(0, copies - 1))
                return quality * Double(copies) + (isLegendary ? -0.5 * extra * extra : copiesMatter ? 0.3 * extra : 0)
            })
            for (index, threat) in Threat.allCases.enumerated() {
                if let help = threat.help(from: card, profile) { effect.goals.append((firstThreat + index, help.points)) }
            }
            if !card.isLand { // the number of lands is worked out separately
                for (index, role) in CardRole.allCases.enumerated() where profile.roles.contains(role) { effect.goals.append((index, 1)) }
                let cost = DeckHelper.bucket(card)
                effect.goals.append((firstCost + cost, 1))
                if cost <= 2 { effect.goals.append((cheapGoal, 1)) }
                if card.frontType.contains("Creature") { effect.goals.append((creatureGoal, 1)) }
                // Removal works by itself, even if it's better with something.
                let stands = !profile.roles.isDisjoint(with: [.removal, .boardWipe])
                for (index, theme) in Theme.allCases.enumerated() {
                    let wants = profile.wants.contains(theme), gives = profile.gives.contains(theme)
                    guard wants || gives else { continue }
                    let needs = wants && !gives && !stands && Self.essential.contains(theme)
                    effect.pairings.append((index, Pairing(wants: wants ? 1 : 0, needs: needs ? 1 : 0, gives: gives ? 1 : 0)))
                }
                for (index, type) in types.enumerated() {
                    let wants = profile.mentions.contains(type), gives = profile.types.contains(type)
                    guard wants || gives else { continue }
                    effect.pairings.append((Theme.allCases.count + index, Pairing(wants: wants ? 1 : 0, gives: gives ? 1 : 0)))
                }
            }
            entries.append(Entry(card: card, quality: quality, most: most, fewest: fewest))
            effects.append(effect)
            counts.append(0)
            add(entries.count - 1, count)
        }
    }

    /// Adds copies of a card, or takes them out if negative.
    mutating func add(_ index: Int, _ copies: Int) {
        guard copies != 0 else { return }
        let effect = effects[index]
        value -= effect.copies[min(counts[index], effect.copies.count - 1)]
        counts[index] += copies
        value += effect.copies[min(counts[index], effect.copies.count - 1)]
        for (index, amount) in effect.goals {
            let old = goals[index].count, new = old + amount * copies
            goals[index].count = new
            value += goals[index].worth[min(new, 150)] - goals[index].worth[min(old, 150)]
        }
        for (index, change) in effect.pairings {
            var pairing = pairings[index]
            value -= pairing.value(enough, plenty)
            pairing.wants += change.wants * copies
            pairing.needs += change.needs * copies
            pairing.gives += change.gives * copies
            value += pairing.value(enough, plenty)
            pairings[index] = pairing
        }
    }

    /// Whether this deck lacks nothing that the other one has enough of.
    func keepsWhatIsGood(in other: DeckStrength) -> Bool {
        goals.indices.allSatisfy { goals[$0].count >= goals[$0].floor || other.goals[$0].count < other.goals[$0].floor }
    }

    /// What adding a copy of each card would be worth.
    func gain(adding index: Int, copies: Int = 1) -> Double {
        var changed = self
        changed.add(index, copies)
        return changed.value - value
    }

    /// The best card to add. Nil if there are no more.
    mutating func bestAddition() -> Int? {
        var best: (index: Int, value: Double)?
        for index in entries.indices where counts[index] < entries[index].most && !entries[index].card.isLand {
            add(index, 1)
            let value = value
            add(index, -1)
            if value > best?.value ?? -.infinity { best = (index, value) }
        }
        return best?.index
    }

    /// The card the deck would miss least. Nil if all have to stay.
    mutating func bestRemoval() -> Int? {
        var best: (index: Int, value: Double)?
        for index in entries.indices where counts[index] > entries[index].fewest && !entries[index].card.isLand {
            add(index, -1)
            let value = value
            add(index, 1)
            if value > best?.value ?? -.infinity { best = (index, value) }
        }
        return best?.index
    }

    /// Exchanges one card for another as long as that makes the deck stronger.
    mutating func improve(limit: Int = 150) {
        for _ in 0..<limit {
            let now = value
            var best: (out: Int, new: Int, value: Double)?
            for out in entries.indices where counts[out] > entries[out].fewest && !entries[out].card.isLand {
                add(out, -1)
                for new in entries.indices where new != out && counts[new] < entries[new].most && !entries[new].card.isLand {
                    add(new, 1)
                    let value = value
                    add(new, -1)
                    if value > best?.value ?? now + 0.01 { best = (out, new, value) }
                }
                add(out, 1)
            }
            guard let best else { return }
            add(best.out, -1)
            add(best.new, 1)
        }
    }
}
