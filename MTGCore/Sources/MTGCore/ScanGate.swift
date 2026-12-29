import Foundation

/// Decides when a stream of camera readings is steady enough to look up, and makes sure that a card
/// lying in front of the camera is handled only once.
public struct ScanGate: Sendable {
    /// Steady looks needed when set and number were read.
    static let looksForPrinting = 2
    /// With only a name, wait a little longer in case the small print comes into focus.
    static let looksForName = 4
    /// With set and number but no name, or a name shared with the previous card, be extra sure.
    static let looksForPrintingAlone = 3
    /// English is by far the most common, and "EN" is easily misread, so be surer of other languages.
    static let looksForOtherLanguage = 4
    /// Empty looks after which the card counts as taken away.
    static let looksForRemoval = 3

    private var best = CardReading()
    /// Everything read at the bottom of the current card so far.
    public private(set) var smallPrint = ""
    /// Everything read near the top of the current card so far.
    public private(set) var titles: [String] = []
    private var printingLooks = 0
    /// How often each language was read with the current set and number.
    private var languageLooks: [String: Int] = [:]
    private var nameLooks = 0
    private var emptyLooks = 0
    private var handled: CardReading?
    /// A set and number that differ from those of the handled card, and how often they were seen in a row.
    private var other = CardReading()
    private var otherLooks = 0

    public init() {}

    /// Something has been read, but not yet often enough to be sure.
    public var isReading: Bool { handled == nil && (nameLooks > 0 || printingLooks > 0) }
    /// The card in view has been dealt with and not been taken away yet.
    public var isDone: Bool { handled != nil }

    /// Feed one look at the camera image. Returns a reading when it is time to look the card up.
    public mutating func ingest(_ reading: CardReading, titles newTitles: [String] = [], smallPrint text: String = "") -> CardReading? {
        guard reading.name != nil || reading.identifiesPrinting else {
            emptyLooks += 1
            if emptyLooks >= Self.looksForRemoval { reset() }
            return nil
        }
        emptyLooks = 0

        if let handled {
            if isStillThere(handled, reading) { return nil }
            reset()
        }
        // With several big texts, a different one can be taken for the name each time. The number settles it.
        let isSameCard = reading.identifiesPrinting && Self.isSamePrinting(reading, best)
        if !isSameCard, let name = reading.name, let previous = best.name, !NameMatcher.isSame(name, previous) { reset() }

        smallPrint += text + "\n"
        titles += newTitles.filter { !titles.contains($0) }
        if let name = reading.name {
            nameLooks += 1
            best.name = name
        }
        if reading.identifiesPrinting {
            if !Self.isSamePrinting(reading, best) {
                printingLooks = 0
                languageLooks = [:]
            }
            printingLooks += 1
            if let language = reading.language { languageLooks[language, default: 0] += 1 }
            best.setCode = reading.setCode
            best.collectorNumber = reading.collectorNumber
            let other = languageLooks.filter { $0.key != "en" }.max { ($0.value, $0.key) < ($1.value, $1.key) }
            best.language = other.flatMap { $0.value > languageLooks["en", default: 0] ? $0.key : nil }
                ?? (languageLooks.isEmpty ? nil : "en")
        }

        let isPrintingSure = printingLooks >= (best.name == nil ? Self.looksForPrintingAlone : Self.looksForPrinting)
        if isPrintingSure, let language = best.language, language != "en",
           languageLooks[language, default: 0] < Self.looksForOtherLanguage { return nil }
        guard isPrintingSure || nameLooks >= Self.looksForName else { return nil }
        let result = isPrintingSure ? best : CardReading(name: best.name)
        handled = result
        return result
    }

    private mutating func isStillThere(_ handled: CardReading, _ reading: CardReading) -> Bool {
        // Some cards share their biggest text, such as an author's name, so a new number also means a new card.
        if handled.identifiesPrinting && reading.identifiesPrinting {
            if Self.isSamePrinting(handled, reading) {
                otherLooks = 0
                return true
            }
            otherLooks = Self.isSamePrinting(other, reading) ? otherLooks + 1 : 1
            other = reading
            if otherLooks >= Self.looksForPrintingAlone { return false }
        }
        guard let name = reading.name, let handledName = handled.name else { return true }
        return NameMatcher.isSame(name, handledName)
    }

    private static func isSamePrinting(_ a: CardReading, _ b: CardReading) -> Bool {
        a.setCode == b.setCode && a.collectorNumber == b.collectorNumber
    }

    /// Forget the current card, so that it can be read again.
    public mutating func reset() {
        self = ScanGate()
    }
}
