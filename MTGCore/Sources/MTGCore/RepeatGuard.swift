import Foundation

/// Stops one card from being added twice when the camera loses it for a moment, or passes over its neighbors.
public struct RepeatGuard: Sendable {
    /// The camera has to see no cards for this long before the last card counts again.
    static let awayTime: TimeInterval = 2
    /// Any card that was added this recently doesn't count again, even if others were added since.
    static let recentTime: TimeInterval = 3

    private var added: [String: (stack: UUID, at: Date)] = [:]
    /// More than one if the user corrected the printing: both the wrong and the right one are this card.
    private var lastKeys: Set<String> = []
    private var lastSeen = Date.distantPast
    private var isLastStillHere = false

    public init() {}

    /// Call for every look that shows a card.
    public mutating func sawCard(at now: Date = Date()) {
        if now.timeIntervalSince(lastSeen) >= Self.awayTime { isLastStillHere = false }
        lastSeen = now
    }

    public mutating func didAdd(_ keys: [String], to stack: UUID, at now: Date = Date()) {
        for key in keys { added[key] = (stack, now) }
        lastKeys = Set(keys)
        isLastStillHere = true
        lastSeen = now
    }

    /// The stack this card was just added to, or nil if it should count as another card.
    public func repeated(_ key: String, at now: Date = Date()) -> UUID? {
        guard let match = added[key] else { return nil }
        let isLast = isLastStillHere && lastKeys.contains(key)
        return isLast || now.timeIntervalSince(match.at) < Self.recentTime ? match.stack : nil
    }
}
