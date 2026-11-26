import Testing
@testable import CachalotCore

struct ChunkQueueTests {
    @Test func playsInArrivalOrder() {
        var q = ChunkQueue()
        q.receive(chunk: 1); q.receive(chunk: 2); q.receiveEnd(); q.receive(chunk: 3)
        #expect(q.next() == .chunk(1))
        #expect(q.next() == .chunk(2))
        #expect(q.next() == .end)
        #expect(q.next() == .chunk(3))
        #expect(q.next() == nil)
    }

    @Test func duplicateIdIsDropped() {
        var q = ChunkQueue()
        #expect(q.receive(chunk: 5) == .accepted)
        #expect(q.receive(chunk: 5) == .duplicate)
        #expect(q.items == [.chunk(5)])
    }

    @Test func smallerIdMeansServerRestarted() {
        var q = ChunkQueue()
        q.receive(chunk: 40); q.receive(chunk: 41)
        #expect(q.receive(chunk: 1) == .acceptedAfterRestart)
        #expect(q.items == [.chunk(1)])
        #expect(q.lastSeen == 1)
    }

    @Test func flushKeepsLastSeenSoLateDuplicatesStayIgnored() {
        var q = ChunkQueue()
        q.receive(chunk: 8); q.flush()
        #expect(q.isEmpty)
        #expect(q.receive(chunk: 8) == .duplicate)
        #expect(q.receive(chunk: 9) == .accepted)
    }

    @Test func consecutiveEndMarkersCollapse() {
        var q = ChunkQueue()
        q.receive(chunk: 1); q.receiveEnd(); q.receiveEnd()
        #expect(q.items == [.chunk(1), .end])
    }

    @Test func upcomingChunksSkipsMarkersAndRespectsLimit() {
        var q = ChunkQueue()
        q.receive(chunk: 1); q.receiveEnd(); q.receive(chunk: 2); q.receive(chunk: 3); q.receive(chunk: 4)
        #expect(q.upcomingChunks(limit: 3) == [1, 2, 3])
    }

    @Test func resetForgetsEverything() {
        var q = ChunkQueue()
        q.receive(chunk: 3); q.reset()
        #expect(q.receive(chunk: 3) == .accepted)
    }
}
