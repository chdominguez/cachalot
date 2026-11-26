import Testing
@testable import CachalotCore

struct ConversationTests {
    @Test func pushToTalkRoundTrip() {
        var c = Conversation()
        _ = c.handle(.connectionChanged(true))
        #expect(c.handle(.hotkeyDown).contains(.startListening(.pushToTalk, keepPreroll: false)))
        #expect(c.indicator == .listening)
        #expect(c.handle(.hotkeyUp) == [.finishListening])
        #expect(c.handle(.transcript("  hola Coordi ")) == [.send("hola Coordi")])
        #expect(c.handle(.sendFinished(success: true)).contains(.earcon(.sent)))
        #expect(c.phase == .waitingForReply)
        _ = c.handle(.playbackStarted)
        #expect(c.indicator == .speaking)
        _ = c.handle(.playbackDrained(replyComplete: true))
        #expect(c.phase == .idle)
    }

    @Test func hotkeyWhileSpeakingStopsTheVoice() {
        var c = Conversation()
        _ = c.handle(.playbackStarted)
        let fx = c.handle(.hotkeyDown)
        #expect(fx.first == .stopPlayback)
        #expect(c.phase == .listening(.pushToTalk))
    }

    @Test func emptyTranscriptSendsNothing() {
        var c = Conversation()
        _ = c.handle(.hotkeyDown); _ = c.handle(.hotkeyUp)
        #expect(!c.handle(.transcript("   ")).contains { if case .send = $0 { true } else { false } })
        #expect(c.phase == .idle)
    }

    @Test func failedSendGoesIdleWithErrorSound() {
        var c = Conversation()
        _ = c.handle(.hotkeyDown); _ = c.handle(.hotkeyUp); _ = c.handle(.transcript("x"))
        #expect(c.handle(.sendFinished(success: false)).contains(.earcon(.error)))
        #expect(c.phase == .idle)
    }

    @Test func conversationModeListensAfterReplyFinishesPlaying() {
        var c = Conversation()
        _ = c.handle(.setConversationMode(true))
        _ = c.handle(.endOfUtterance); _ = c.handle(.transcript("hola")); _ = c.handle(.sendFinished(success: true))
        _ = c.handle(.playbackStarted)
        // A pause in generation: not the end of the reply, don't listen yet.
        #expect(c.handle(.playbackDrained(replyComplete: false)) == [.armBargeIn(false)])
        #expect(c.phase == .waitingForReply)
        _ = c.handle(.playbackStarted)
        let fx = c.handle(.playbackDrained(replyComplete: true))
        #expect(fx.contains(.startListening(.handsFree, keepPreroll: false)))
        #expect(c.phase == .listening(.handsFree))
    }

    @Test func neverListensWhilePlaying() {
        var c = Conversation()
        _ = c.handle(.setConversationMode(true)) // starts listening
        _ = c.handle(.noSpeechTimeout)
        _ = c.handle(.playbackStarted)
        #expect(c.phase == .speaking)
        // Recognizer events that sneak in during playback are ignored.
        #expect(c.handle(.endOfUtterance).isEmpty)
        #expect(c.handle(.noSpeechTimeout).isEmpty)
    }

    @Test func handsFreeSilenceGoesIdle() {
        var c = Conversation()
        _ = c.handle(.setConversationMode(true))
        #expect(c.handle(.noSpeechTimeout).contains(.cancelListening))
        #expect(c.phase == .idle)
        #expect(c.conversationMode)
    }

    @Test func bargeInOnlyInConversationModeWithEchoCancellation() {
        var c = Conversation()
        _ = c.handle(.playbackStarted)
        #expect(c.handle(.bargeIn).isEmpty)

        var d = Conversation()
        _ = d.handle(.setConversationMode(true)); _ = d.handle(.noSpeechTimeout)
        #expect(d.handle(.playbackStarted) == [.armBargeIn(true)])
        #expect(d.handle(.bargeIn).contains(.startListening(.handsFree, keepPreroll: true)))

        var e = Conversation()
        e.bargeInSupported = false
        _ = e.handle(.setConversationMode(true)); _ = e.handle(.noSpeechTimeout)
        #expect(e.handle(.playbackStarted).isEmpty)
        #expect(e.handle(.bargeIn).isEmpty)
    }

    @Test func hotkeyTakesOverHandsFreeListening() {
        var c = Conversation()
        _ = c.handle(.setConversationMode(true))
        #expect(c.handle(.hotkeyDown).isEmpty)
        #expect(c.handle(.hotkeyUp) == [.finishListening])
    }

    @Test func muteStopsVoice() {
        var c = Conversation()
        _ = c.handle(.playbackStarted)
        #expect(c.handle(.setMuted(true)).contains(.stopPlayback))
        #expect(c.phase == .idle)
    }

    @Test func turningConversationModeOffWhileListeningCancels() {
        var c = Conversation()
        _ = c.handle(.setConversationMode(true))
        #expect(c.handle(.setConversationMode(false)).contains(.cancelListening))
        #expect(c.phase == .idle)
    }

    @Test func disconnectedIndicatorOnlyWhenIdle() {
        var c = Conversation()
        #expect(c.indicator == .disconnected)
        _ = c.handle(.hotkeyDown)
        #expect(c.indicator == .listening)
    }

    @Test func endMarkerAfterPlaybackAlreadyDrained() {
        var c = Conversation()
        _ = c.handle(.setConversationMode(true)); _ = c.handle(.noSpeechTimeout)
        _ = c.handle(.playbackStarted)
        _ = c.handle(.playbackDrained(replyComplete: false))
        #expect(c.phase == .waitingForReply)
        #expect(c.handle(.playbackDrained(replyComplete: true)).contains(.startListening(.handsFree, keepPreroll: false)))
    }
}
