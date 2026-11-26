import Testing
@testable import CachalotCore

struct EndpointerTests {
    /// Feeds 20 ms frames of the given level from `from` to `to` seconds, returning non-`.none` decisions.
    static func run(_ e: inout Endpointer, level: Float, from: Double, to: Double) -> [(Double, Endpointer.Decision)] {
        var out: [(Double, Endpointer.Decision)] = []
        var t = from
        while t < to - 1e-9 {
            let d = e.process(levelDB: level, at: t)
            if d != .none { out.append((t, d)) }
            t += 0.02
        }
        return out
    }

    @Test func speechThenSilenceEndsAfterAboutOnePointFiveSeconds() {
        var e = Endpointer(startTime: 0)
        _ = Self.run(&e, level: -60, from: 0, to: 0.5)
        let start = Self.run(&e, level: -20, from: 0.5, to: 2.0)
        #expect(start.map(\.1) == [.speechStarted])
        let end = Self.run(&e, level: -60, from: 2.0, to: 5.0)
        #expect(end.map(\.1) == [.endOfUtterance])
        #expect(abs(end[0].0 - 3.5) < 0.05)
    }

    @Test func silenceTimesOutAfterEightSeconds() {
        var e = Endpointer(startTime: 0)
        let out = Self.run(&e, level: -65, from: 0, to: 10)
        #expect(out.map(\.1) == [.noSpeechTimeout])
        #expect(abs(out[0].0 - 8) < 0.05)
    }

    @Test func shortClickIsNotSpeech() {
        var e = Endpointer(startTime: 0)
        _ = Self.run(&e, level: -60, from: 0, to: 1)
        #expect(Self.run(&e, level: -10, from: 1, to: 1.06).isEmpty)
        #expect(!e.hasSpeech)
    }

    @Test func steadyLoudFanDoesNotKeepTheMicOpenForever() {
        var e = Endpointer(startTime: 0)
        // A fan louder than the initial threshold looks like speech at first...
        let out = Self.run(&e, level: -38, from: 0, to: 30)
        // ...but the floor adapts and the "utterance" ends, so hands-free listening closes.
        #expect(out.map(\.1) == [.speechStarted, .endOfUtterance])
        #expect(e.noiseFloorDB > -49)
    }

    @Test func quietFanRaisesTheFloor() {
        var e = Endpointer(startTime: 0)
        _ = Self.run(&e, level: -44, from: 0, to: 4)
        #expect(e.noiseFloorDB > -45.5)
        #expect(!e.hasSpeech)
    }

    @Test func transcriptActivityKeepsUtteranceOpen() {
        var e = Endpointer(startTime: 0)
        _ = Self.run(&e, level: -20, from: 0, to: 0.5)
        _ = Self.run(&e, level: -60, from: 0.5, to: 1.5)
        e.noteTranscriptActivity(at: 1.5)
        let end = Self.run(&e, level: -60, from: 1.5, to: 4)
        #expect(abs(end[0].0 - 3.0) < 0.05)
    }

    @Test func pushToTalkNeverEndsOnItsOwn() {
        var e = Endpointer(config: .pushToTalk, startTime: 0)
        _ = Self.run(&e, level: -20, from: 0, to: 1)
        #expect(Self.run(&e, level: -60, from: 1, to: 20).isEmpty)
    }

    @Test func bargeInNeedsSustainedLoudSpeech() {
        var e = Endpointer(config: .bargeIn, startTime: 0)
        _ = Self.run(&e, level: -55, from: 0, to: 1)
        #expect(Self.run(&e, level: -20, from: 1, to: 1.2).isEmpty)
        #expect(Self.run(&e, level: -20, from: 1.2, to: 1.5).map(\.1) == [.speechStarted])
    }
}
