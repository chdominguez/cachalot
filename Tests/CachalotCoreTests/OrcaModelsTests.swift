import Foundation
import Testing
@testable import CachalotCore

struct OrcaModelsTests {
    @Test func decodesBotChatsAndPicksHome() throws {
        let json = """
        {"id":"x","ok":true,"result":{"bot":"Coordi","chats":[
          {"id":"a","title":"Old","lastActivityAt":5,"home":false,"closed":false},
          {"id":"b","title":"Home","lastActivityAt":1,"home":true,"closed":false}]}}
        """
        let env = try JSONDecoder().decode(Orca.Envelope<Orca.BotChats>.self, from: Data(json.utf8))
        let chats = try #require(env.result?.chats)
        #expect(Orca.pickChat(chats)?.id == "b")
        #expect(Orca.pickChat(chats, preferredTitle: "old")?.id == "a")
    }

    @Test func closedChatsAreSkipped() {
        let chats = [Orca.BotChat(id: "a", title: "Home", lastActivityAt: 9, home: true, closed: true),
                     Orca.BotChat(id: "b", title: "Other", lastActivityAt: 1, home: false, closed: false)]
        #expect(Orca.pickChat(chats)?.id == "b")
    }

    @Test func lastUserMessageFromTranscript() throws {
        let json = """
        {"ok":true,"result":{"orcaSessionId":"s","entries":[
          {"kind":"message","role":"user","text":"uno"},{"kind":"tool","name":"Bash"},
          {"kind":"message","role":"assistant","text":"vale"},{"kind":"message","role":"user","text":"dos"}]}}
        """
        let env = try JSONDecoder().decode(Orca.Envelope<Orca.Transcript>.self, from: Data(json.utf8))
        #expect(env.result?.lastUserMessage == "dos")
    }

    @Test func errorEnvelope() throws {
        let json = #"{"ok":false,"error":{"code":"nope","message":"bad"}}"#
        let env = try JSONDecoder().decode(Orca.Envelope<Orca.Bots>.self, from: Data(json.utf8))
        #expect(env.error == Orca.APIError(code: "nope", message: "bad"))
    }

    @Test func sameMessageIgnoresWhitespace() {
        #expect(Orca.sameMessage(EsFixture.string("orca_models", "spaced"), EsFixture.string("orca_models", "plain")))
        #expect(!Orca.sameMessage(EsFixture.string("orca_models", "hello"), EsFixture.string("orca_models", "goodbye")))
    }

    @Test func voiceURLDerivedFromServerHost() {
        let env = Orca.Environment(id: "e", name: "home-server",
                                   endpoints: [.init(kind: "websocket", endpoint: "ws://100.64.0.7:6768")])
        #expect(Orca.defaultVoiceURL(for: env)?.absoluteString == "http://100.64.0.7:6790")
    }
}
