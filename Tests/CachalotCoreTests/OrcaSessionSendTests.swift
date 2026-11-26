import Foundation
import Testing
@testable import CachalotCore

struct OrcaSessionSendTests {
    @Test func canonicalJSONSortsKeysAndEscapesLikeJavaScript() {
        let v: [String: Any] = ["b": 1, "a": ["z": "x\"y\n", "c": [true, NSNull()]], "ñ": "día/€"]
        #expect(OrcaSessionSend.canonicalJSON(v) == #"{"a":{"c":[true,null],"z":"x\"y\n"},"b":1,"ñ":"día/€"}"#)
        #expect(OrcaSessionSend.canonicalJSON("\u{01}") == #""\u0001""#)
    }

    @Test func sendParamsShape() throws {
        let p = OrcaSessionSend.params(sessionId: "s1", text: "hola  \n", fence: 7, operationId: "1795700000000-" + String(repeating: "a", count: 32))
        let env = try #require(p["envelope"] as? [String: Any])
        #expect(env["sessionId"] as? String == "s1")
        #expect(env["expectedRuntimeFence"] as? Int == 7)
        let body = try #require(p["body"] as? [String: Any])
        #expect(OrcaSessionSend.canonicalJSON(body) == #"{"blocks":[{"text":"hola","type":"text"}],"kind":"message","role":"user"}"#)
        // sha256 of {"fields":{"body":…},"method":"agentSession.send","sessionId":"s1"}
        #expect(env["payloadFingerprint"] as? String == OrcaSessionSend.fingerprint(sessionId: "s1", fields: ["body": body]))
        #expect((env["payloadFingerprint"] as? String)?.count == 64)
    }

    @Test func noFenceWhenUnknown() {
        let p = OrcaSessionSend.params(sessionId: "s", text: "x", fence: nil)
        #expect((p["envelope"] as? [String: Any])?["expectedRuntimeFence"] == nil)
    }

    @Test func operationIdFormat() {
        let id = OrcaSessionSend.operationId(now: Date(timeIntervalSince1970: 1_795_700_000.123))
        #expect(id.wholeMatch(of: /\d{13}-[0-9a-f]{32}/) != nil)
    }
}
