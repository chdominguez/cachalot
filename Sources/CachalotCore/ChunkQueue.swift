import Foundation

/// Ordered queue of audio chunk ids and end-of-reply markers coming from `/events`.
///
/// Ids are monotonically increasing while the voice server runs and restart at 1 when it
/// restarts. A repeated id is dropped; a smaller id means the server restarted, so whatever
/// is still pending from before is stale and gets discarded.
public struct ChunkQueue: Equatable, Sendable {
    public enum Item: Equatable, Sendable {
        case chunk(Int)
        /// The reply that the previous chunks belong to is complete.
        case end
    }

    public enum Receipt: Equatable, Sendable {
        case accepted
        case duplicate
        /// The server restarted; the queue was reset before accepting the id.
        case acceptedAfterRestart
    }

    public private(set) var items: [Item] = []
    public private(set) var lastSeen: Int?

    public init() {}

    public var isEmpty: Bool { items.isEmpty }

    @discardableResult
    public mutating func receive(chunk id: Int) -> Receipt {
        var receipt = Receipt.accepted
        if let last = lastSeen {
            if id == last { return .duplicate }
            if id < last {
                items.removeAll()
                receipt = .acceptedAfterRestart
            }
        }
        lastSeen = id
        items.append(.chunk(id))
        return receipt
    }

    public mutating func receiveEnd() {
        if items.last == .end { return }
        items.append(.end)
    }

    /// Takes the next item to play.
    public mutating func next() -> Item? {
        items.isEmpty ? nil : items.removeFirst()
    }

    /// The first `limit` chunk ids still waiting, in play order, for prefetching.
    public func upcomingChunks(limit: Int) -> [Int] {
        var ids: [Int] = []
        for item in items {
            if case .chunk(let id) = item { ids.append(id) }
            if ids.count == limit { break }
        }
        return ids
    }

    /// Drops pending audio (barge-in, mute) but keeps `lastSeen`, so late duplicates stay ignored.
    public mutating func flush() {
        items.removeAll()
    }

    /// Forget everything, as after a reconnect.
    public mutating func reset() {
        items.removeAll()
        lastSeen = nil
    }
}
