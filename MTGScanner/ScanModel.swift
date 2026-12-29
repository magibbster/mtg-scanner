import Foundation
import MTGCore
import Observation

/// Turns what the camera reads into cards in the collection.
@MainActor @Observable
final class ScanModel {
    enum Status: Equatable {
        case looking
        case lookingUp(String)
        case added(UUID)
        case failed(String)
    }

    /// What the frame around the card shows.
    enum Phase {
        case empty, reading, done, failed
    }

    struct Choice: Identifiable {
        let id = UUID()
        let name: String
        let likely: [ScryfallCard]
        let others: [ScryfallCard]
        var language = "en"
        /// The wrongly identified card this choice corrects, if any.
        var replacing: UUID?
    }

    private(set) var status = Status.looking
    private(set) var phase = Phase.empty
    private(set) var addedCount = 0
    /// The card in view was not added, because it had only just been.
    private(set) var isRepeat = false
    /// Kept when the app closes, until the user starts over.
    var log = ScanLog() {
        didSet { if Self.savesLog { UserDefaults.standard.set(try? JSONEncoder().encode(log), forKey: "scanLog") } }
    }
    /// The card is still in view, or was read again, so the user may be trying to scan another copy.
    private(set) var suggestsMoreCopies = false
    /// Set when the user has to say which printing they have.
    var choice: Choice?

    // Applied to every card scanned from now on. The camera can't tell these apart.
    var foil = false
    var condition = Condition.nearMint
    /// The binder that scanned cards go into.
    var location: UUID?

    @ObservationIgnored private var gate = ScanGate()
    @ObservationIgnored private var repeats = RepeatGuard()
    @ObservationIgnored private var addedAt = Date.distantPast

    private static var savesLog: Bool {
        #if DEBUG
        !ProcessInfo.processInfo.arguments.contains("-sampleData")
        #else
        true
        #endif
    }

    init() {
        if Self.savesLog, let data = UserDefaults.standard.data(forKey: "scanLog"),
           let saved = try? JSONDecoder().decode(ScanLog.self, from: data) { log = saved }
    }

    func look(_ look: CardPhotoReader.Look, store: CollectionStore) {
        var seen = CardTextParser.parse(smallPrint: look.smallPrint)
        seen.name = look.name
        if seen.name != nil || seen.identifiesPrinting { repeats.sawCard() }
        if case .lookingUp = status { return }
        guard choice == nil else { return }
        let ready = gate.ingest(seen, titles: look.titles, smallPrint: look.smallPrint)
        updatePhase()
        if phase == .done, !suggestsMoreCopies, Date().timeIntervalSince(addedAt) > 3 { suggestsMoreCopies = true }
        if gate.isReading, let set = seen.setCode, let number = seen.collectorNumber {
            store.client.prepare(set: set, number: number)
        }
        guard let reading = ready else { return }
        let smallPrint = gate.smallPrint, titles = gate.titles
        status = .lookingUp(reading.name ?? "card")
        updatePhase()
        Task {
            do {
                switch try await store.client.identify(reading, titles: titles, smallPrint: smallPrint, foil: foil) {
                case .exact(let card):
                    if skipRepeat(of: [card], store: store) { break }
                    let language = await store.client.language(of: card, reading: reading, titles: titles)
                    add(card, language: language, to: store)
                case .choosePrinting(let likely, let others):
                    if skipRepeat(of: likely + others, store: store) { break }
                    var language = "en"
                    if let card = (likely + others).first {
                        language = await store.client.language(of: card, reading: reading, titles: titles)
                    }
                    status = .looking
                    choice = Choice(name: (likely + others).first?.name ?? "", likely: likely, others: others, language: language)
                }
            } catch ScryfallError.notFound {
                status = .failed("Couldn't recognize this card. You can add it by the set code and number at its bottom left.")
            } catch {
                status = .failed(error.localizedDescription)
            }
            updatePhase()
        }
    }

    private func updatePhase() {
        let new: Phase
        if case .lookingUp = status {
            new = .reading
        } else if gate.isReading {
            new = .reading
        } else if !gate.isDone {
            new = .empty
        } else if case .failed = status {
            new = .failed
        } else if case .added = status {
            new = .done
        } else {
            new = .empty
        }
        if new != phase { phase = new }
        if new != .done && suggestsMoreCopies { suggestsMoreCopies = false }
    }

    /// A foil and a regular copy of the same card are different cards.
    private func key(_ cardID: String) -> String { "\(cardID) \(foil)" }

    private func skipRepeat(of cards: [ScryfallCard], store: CollectionStore) -> Bool {
        // If the user has removed the card since, they may want to scan it again.
        guard let stack = cards.lazy.compactMap({ self.repeats.repeated(self.key($0.id)) }).first,
              store.entry(stack) != nil else { return false }
        status = .added(stack)
        isRepeat = true
        suggestsMoreCopies = true
        return true
    }

    func add(_ card: ScryfallCard, language: String = "en", insteadOf wrong: String? = nil, to store: CollectionStore) {
        let id = store.add(card, finish: foil ? .foil : .nonfoil, condition: condition, language: language, location: location)
        repeats.didAdd([card.id, wrong].compactMap { $0 }.map(key), to: id)
        isRepeat = false
        suggestsMoreCopies = false
        addedAt = Date()
        if let entry = store.entry(id) { log.add(entry) }
        status = .added(id)
        addedCount += 1
        updatePhase()
        choice = nil
    }

    func pick(_ card: ScryfallCard, for choice: Choice, store: CollectionStore) {
        let wrong = choice.replacing.flatMap { store.entry($0) }
        if let wrong { changeCopies(of: wrong, by: -1, store: store) }
        add(card, language: choice.language, insteadOf: wrong?.scryfallID, to: store)
    }

    /// Adds or removes one copy of a card that was just scanned.
    func changeCopies(of entry: CollectionEntry, by amount: Int, store: CollectionStore) {
        store.changeQuantity(entry.id, by: amount)
        isRepeat = false
        suggestsMoreCopies = false
        addedAt = Date()
        if amount > 0 { log.add(entry) } else { log.removeLast(of: entry.id) }
    }

    /// Lets the user swap the card that was just added for another printing.
    func correct(_ entry: CollectionEntry, store: CollectionStore) {
        status = .lookingUp(entry.name)
        Task {
            do {
                let printings = try await store.client.printings(of: entry.name)
                choice = Choice(name: entry.name, likely: [], others: printings.filter { $0.id != entry.scryfallID },
                                language: entry.language, replacing: entry.id)
            } catch {
                store.errorMessage = "Other printings couldn't be loaded. \(error.localizedDescription)"
            }
            status = .added(entry.id)
        }
    }

    /// Clears the last result, so that it isn't there when the user comes back to scanning.
    func leave() {
        switch status {
        case .added:
            // The gate still knows the card, so it isn't added again if it's still in view.
            status = .looking
            updatePhase()
        case .failed: retry()
        case .looking, .lookingUp: break
        }
    }

    func retry() {
        gate.reset()
        status = .looking
        updatePhase()
    }
}
