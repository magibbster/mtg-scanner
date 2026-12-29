import Foundation

/// The cards scanned since the count was last started over, to check against the pile on the table.
public struct ScanLog: Codable, Sendable {
    public struct Item: Codable, Identifiable, Sendable {
        public private(set) var id = UUID()
        public let stack: UUID
        public let name: String
        public let printing: String
    }

    /// Oldest first, with one item for each copy.
    public private(set) var items: [Item] = []

    public init() {}

    public mutating func add(_ entry: CollectionEntry) {
        items.append(Item(stack: entry.id, name: entry.name, printing: "\(entry.setName) #\(entry.collectorNumber)"))
    }

    /// Takes out the latest copy, if there is one.
    public mutating func removeLast(of stack: UUID) {
        if let index = items.lastIndex(where: { $0.stack == stack }) { items.remove(at: index) }
    }

    public mutating func startOver() { items = [] }
}
