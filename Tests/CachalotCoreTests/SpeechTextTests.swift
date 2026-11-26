import Testing
@testable import CachalotCore

struct SpeechTextTests {
    @Test func dropsCodeBlocksAndURLs() {
        let md = "Aquí lo tienes:\n\n```swift\nlet x = 1\n```\n\nMira https://example.com/a?b=1 para más."
        #expect(SpeechText.clean(md) == "Aquí lo tienes: Mira para más.")
    }

    @Test func keepsLinkLabelsAndInlineCode() {
        #expect(SpeechText.clean("Abre [el informe](http://x/y) y ejecuta `npm test`.") == "Abre el informe y ejecuta npm test.")
    }

    @Test func stripsMarkdownMarkupAndTables() {
        let md = "## Estado\n- **Hecho**: la PR\n- Falta *revisar*\n\n| a | b |\n|---|---|\n| 1 | 2 |"
        #expect(SpeechText.clean(md) == "Estado. Hecho: la PR. Falta revisar.")
    }

    @Test func splitsIntoSentencesMergingShortOnes() {
        let s = SpeechText.sentences("Vale. He terminado la primera parte del trabajo. Ahora sigo con la segunda. Sí.")
        #expect(s == ["Vale. He terminado la primera parte del trabajo.", "Ahora sigo con la segunda. Sí."])
    }

    @Test func shortFirstSentenceStillStartsQuickly() {
        #expect(SpeechText.sentences("Hola, Christian. Te cuento lo que he encontrado hoy en el repositorio.").first == "Hola, Christian.")
    }

    @Test func textWithoutPunctuationIsOnePiece() {
        #expect(SpeechText.sentences("sin puntos al final") == ["sin puntos al final"])
    }
}

struct ReplyTrackerTests {
    typealias E = ReplyTracker.Entry

    @Test func firstReadOnlyRecordsHistory() {
        var t = ReplyTracker()
        #expect(t.newReplies(in: [E(role: "user", text: "hola"), E(role: "assistant", text: "buenas")]).isEmpty)
    }

    @Test func reportsNewAssistantMessagesInOrder() {
        var t = ReplyTracker()
        _ = t.newReplies(in: [E(role: "user", text: "a"), E(role: "assistant", text: "1")])
        let new = t.newReplies(in: [E(role: "user", text: "a"), E(role: "assistant", text: "1"),
                                    E(role: "user", text: "b"), E(role: "assistant", text: "mirando"),
                                    E(role: "tool", text: ""), E(role: "assistant", text: "hecho")])
        #expect(new == ["mirando", "hecho"])
    }

    @Test func sameTextInADifferentTurnIsSpokenAgain() {
        var t = ReplyTracker()
        _ = t.newReplies(in: [E(role: "user", text: "a"), E(role: "assistant", text: "Hecho.")])
        #expect(t.newReplies(in: [E(role: "user", text: "a"), E(role: "assistant", text: "Hecho."),
                                  E(role: "user", text: "b"), E(role: "assistant", text: "Hecho.")]) == ["Hecho."])
    }

    @Test func windowSlidingDoesNotRepeat() {
        var t = ReplyTracker()
        _ = t.newReplies(in: [E(role: "user", text: "a"), E(role: "assistant", text: "1"), E(role: "assistant", text: "2")])
        // The read window moved past the user message: the orphaned reply is not new.
        #expect(t.newReplies(in: [E(role: "assistant", text: "2")]).isEmpty)
        #expect(t.newReplies(in: [E(role: "assistant", text: "2"), E(role: "user", text: "c"), E(role: "assistant", text: "3")]) == ["3"])
    }
}
