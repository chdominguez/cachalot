import Testing
@testable import CachalotCore

struct SSEParserTests {
    @Test func dataEventDefaultsToMessage() {
        var p = SSEParser()
        #expect(p.feed("data: 7\n\n") == [.event(SSEEvent(data: "7"))])
    }

    @Test func namedEndEvent() {
        var p = SSEParser()
        #expect(p.feed("event: end\ndata: 12\n\n") == [.event(SSEEvent(event: "end", data: "12"))])
    }

    @Test func pingCommentIsReported() {
        var p = SSEParser()
        #expect(p.feed(": ping\n\n") == [.comment("ping")])
    }

    @Test func eventSplitAcrossChunks() {
        var p = SSEParser()
        #expect(p.feed("da").isEmpty)
        #expect(p.feed("ta: 4").isEmpty)
        #expect(p.feed("2\n").isEmpty)
        #expect(p.feed("\n") == [.event(SSEEvent(data: "42"))])
    }

    @Test func crlfSplitBetweenChunksIsOneLineEnding() {
        var p = SSEParser()
        #expect(p.feed("data: 1\r").isEmpty)
        #expect(p.feed("\n\r\n") == [.event(SSEEvent(data: "1"))])
    }

    @Test func bareCRLineEndings() {
        var p = SSEParser()
        #expect(p.feed("data: 3\r\r") == [.event(SSEEvent(data: "3"))])
    }

    @Test func multiLineDataIsJoined() {
        var p = SSEParser()
        #expect(p.feed("data: a\ndata: b\n\n") == [.event(SSEEvent(data: "a\nb"))])
    }

    @Test func eventTypeDoesNotLeakIntoNextEvent() {
        var p = SSEParser()
        let out = p.feed("event: end\ndata: 5\n\ndata: 6\n\n")
        #expect(out == [.event(SSEEvent(event: "end", data: "5")), .event(SSEEvent(data: "6"))])
    }

    @Test func blankLineWithoutDataDispatchesNothing() {
        var p = SSEParser()
        #expect(p.feed("event: end\n\n").isEmpty)
    }

    @Test func idIsRemembered() {
        var p = SSEParser()
        #expect(p.feed("id: 9\ndata: x\n\ndata: y\n\n") == [
            .event(SSEEvent(data: "x", id: "9")), .event(SSEEvent(data: "y", id: "9")),
        ])
    }

    @Test func noSpaceAfterColonAndUnknownFields() {
        var p = SSEParser()
        #expect(p.feed("retry: 100\nfoo: bar\ndata:8\n\n") == [.event(SSEEvent(data: "8"))])
    }

    @Test func realisticStream() {
        var p = SSEParser()
        let out = p.feed(": ping\n\ndata: 1\n\ndata: 2\n\nevent: end\ndata: 2\n\n")
        #expect(out == [
            .comment("ping"), .event(SSEEvent(data: "1")), .event(SSEEvent(data: "2")),
            .event(SSEEvent(event: "end", data: "2")),
        ])
    }
}
