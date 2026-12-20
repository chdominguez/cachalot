import Testing
@testable import CachalotCore

private func fx(_ key: String) -> String { EsFixture.string("speech_text", key) }

struct SpeechTextTests {
    @Test func dropsCodeBlocksAndURLs() {
        #expect(SpeechText.clean(fx("code_block_md")) == fx("code_block_clean"))
    }

    @Test func keepsLinkLabelsAndInlineCode() {
        #expect(SpeechText.clean(fx("link_md")) == fx("link_clean"))
    }

    @Test func stripsMarkdownMarkupAndTables() {
        #expect(SpeechText.clean(fx("markup_md")) == fx("markup_clean"))
    }

    @Test func splitsIntoSentencesMergingShortOnes() {
        let s = SpeechText.sentences(fx("sentences_in"))
        #expect(s == EsFixture.strings("speech_text", "sentences_out"))
    }

    @Test func shortFirstSentenceStillStartsQuickly() {
        #expect(SpeechText.sentences(fx("short_first_in")).first == fx("short_first_out"))
    }

    @Test func textWithoutPunctuationIsOnePiece() {
        #expect(SpeechText.sentences(fx("no_punctuation")) == [fx("no_punctuation")])
    }
}

struct ReplyTrackerTests {
    typealias E = ReplyTracker.Entry

    @Test func firstReadOnlyRecordsHistory() {
        var t = ReplyTracker()
        #expect(t.newReplies(in: [E(role: "user", text: fx("greeting")), E(role: "assistant", text: fx("reply_first"))]).isEmpty)
    }

    @Test func reportsNewAssistantMessagesInOrder() {
        var t = ReplyTracker()
        _ = t.newReplies(in: [E(role: "user", text: "a"), E(role: "assistant", text: "1")])
        let new = t.newReplies(in: [E(role: "user", text: "a"), E(role: "assistant", text: "1"),
                                    E(role: "user", text: "b"), E(role: "assistant", text: fx("reply_progress")),
                                    E(role: "tool", text: ""), E(role: "assistant", text: fx("reply_done"))])
        #expect(new == [fx("reply_progress"), fx("reply_done")])
    }

    @Test func sameTextInADifferentTurnIsSpokenAgain() {
        var t = ReplyTracker()
        _ = t.newReplies(in: [E(role: "user", text: "a"), E(role: "assistant", text: fx("reply_done_stop"))])
        #expect(t.newReplies(in: [E(role: "user", text: "a"), E(role: "assistant", text: fx("reply_done_stop")),
                                  E(role: "user", text: "b"), E(role: "assistant", text: fx("reply_done_stop"))]) == [fx("reply_done_stop")])
    }

    @Test func windowSlidingDoesNotRepeat() {
        var t = ReplyTracker()
        _ = t.newReplies(in: [E(role: "user", text: "a"), E(role: "assistant", text: "1"), E(role: "assistant", text: "2")])
        // The read window moved past the user message: the orphaned reply is not new.
        #expect(t.newReplies(in: [E(role: "assistant", text: "2")]).isEmpty)
        #expect(t.newReplies(in: [E(role: "assistant", text: "2"), E(role: "user", text: "c"), E(role: "assistant", text: "3")]) == ["3"])
    }
}
