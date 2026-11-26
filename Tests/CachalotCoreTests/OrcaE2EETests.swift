import CryptoKit
import Foundation
import Testing
@testable import CachalotCore

/// Reference values come from libsodium (PyNaCl) and from Orca's own
/// `mobile-e2ee-v2-fixtures.js` (MOBILE_E2EE_V2_VECTOR).
struct NaClTests {
    let key = [UInt8](repeating: 7, count: 32)
    let nonce = Array(UInt8(0)..<24)

    func sha(_ b: [UInt8]) -> String { Array(SHA256.hash(data: b)).hex }

    @Test func secretboxMatchesLibsodium() throws {
        #expect(sha(try NaCl.secretbox([], nonce: nonce, key: key)) == "d650c4c3e9d8c11cf2eec6a0ba1356eedbee0e8a65c79c7c3ff4e3ba845a52a3")
        #expect(sha(try NaCl.secretbox(Array("hola".utf8), nonce: nonce, key: key)) == "e9fe4e4bc165f0c5551c2d22399b60f3c7ba518caa533ac79a905c96b319ad2d")
        let long = Array((0..<3).flatMap { _ in Array(UInt8(0)...UInt8(255)) }) + Array("tail".utf8)
        let box = try NaCl.secretbox(long, nonce: nonce, key: key)
        #expect(Array(box.prefix(32)).hex == "be609e9ef5e404c85d80046a37ace48d9a1feb4c8f7064c2ed9949003ddb4f98")
        #expect(sha(box) == "8344ab49678dece3bb69173bfe911fa541c8c5429254e7a0ad055c78c961b2d4")
        #expect(try NaCl.secretboxOpen(box, nonce: nonce, key: key) == long)
    }

    @Test func tamperedBoxIsRejected() throws {
        var box = try NaCl.secretbox(Array("hola".utf8), nonce: nonce, key: key)
        box[box.count - 1] ^= 1
        #expect(throws: NaCl.Failure.forged) { try NaCl.secretboxOpen(box, nonce: nonce, key: key) }
    }

    @Test func boxBeforeMatchesLibsodium() throws {
        let sk = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: Array(UInt8(1)...UInt8(32)))
        let peer = [UInt8](hex: "5714769d116bf76436ae74bc793d2c30ad1903c59ac5273805c7e2698b410c36")!
        #expect(try OrcaE2EE.sharedSecret(clientKey: sk, serverPublic: peer).hex
                == "72da8bbbf5a0760cea2a1d1f2c5f19d54f292f8e7a1dd292b7a86a567ceabc69")
    }
}

struct OrcaE2EETests {
    func fixture() -> (OrcaE2EE.Hello, OrcaE2EE.Ready) {
        let ctx = OrcaE2EE.Context(transport: "relay", relayHostId: "AbCdEf0123_-xyZ9")
        let hello = OrcaE2EE.Hello(clientPublicKey: .init(repeating: 1, count: 32), clientNonce: .init(repeating: 2, count: 32), context: ctx)
        let ready = OrcaE2EE.Ready(desktopPublicKey: .init(repeating: 3, count: 32), clientNonce: .init(repeating: 2, count: 32),
                                   desktopNonce: .init(repeating: 4, count: 32), context: ctx)
        return (hello, ready)
    }

    @Test func transcriptAndKeysMatchOrcaVector() {
        let (hello, ready) = fixture()
        #expect(OrcaE2EE.transcript(hello: hello, ready: ready).count == 1347)
        let keys = OrcaE2EE.deriveKeys(sharedSecret: .init(repeating: 5, count: 32), hello: hello, ready: ready)
        #expect(keys.transcriptHash.hex == "ca6385f8bbf64a223fdd59587bfb67e2373891ce9e6d85ab41df8b7a20a168e3")
        #expect(keys.mobileToDesktop.hex == "df17ff534df77fd3a30999f4e6200c8fcedefbb15d369301ca62c3cdfea9559a")
        #expect(keys.desktopToMobile.hex == "71365fcf8212a6d63caf909ee28de3c8f689682ef298a374136055e0ab1cde4a")
        #expect(keys.sessionId.hex == "339ae1f2bdff63481857d2813c2f19dd1f5aa4824705d5e5daeb25dae7b9196e")
    }

    @Test func frameRoundTripAndCounterCheck() throws {
        let key = [UInt8](repeating: 9, count: 32), sid = [UInt8](repeating: 8, count: 32)
        let frame = try OrcaE2EE.seal(Array("{}".utf8), key: key, sessionId: sid, direction: .mobileToDesktop, kind: .text, counter: 3)
        #expect(try OrcaE2EE.open(frame, key: key, sessionId: sid, direction: .mobileToDesktop, kind: .text, counter: 3) == Array("{}".utf8))
        #expect(throws: OrcaE2EE.Failure.badFrame) {
            try OrcaE2EE.open(frame, key: key, sessionId: sid, direction: .mobileToDesktop, kind: .text, counter: 4)
        }
    }

    @Test func readyValidation() throws {
        let (hello, _) = fixture()
        let b = { (n: UInt8) in Data(repeating: n, count: 32).base64EncodedString() }
        var json: [String: Any] = [
            "type": "e2ee_ready", "v": 2, "desktopPublicKeyB64": b(3), "clientNonceB64": b(2), "desktopNonceB64": b(4),
            "selection": ["framing": 2, "payloadKinds": ["text", "binary"]],
            "context": ["protocol": "orca-mobile-e2ee", "initiator": "mobile", "responder": "desktop", "transport": "relay", "relayHostId": "AbCdEf0123_-xyZ9"],
        ]
        #expect(try OrcaE2EE.Ready(json: json, hello: hello).desktopNonce == .init(repeating: 4, count: 32))
        json["extra"] = 1
        #expect(throws: (any Error).self) { try OrcaE2EE.Ready(json: json, hello: hello) }
    }

    @Test func parsesPairingLink() throws {
        let offer = OrcaPairingOffer(endpoint: "ws://100.64.0.7:6768", deviceToken: String(repeating: "a", count: 48),
                                     publicKeyB64: Data(repeating: 3, count: 32).base64EncodedString())
        let code = try JSONEncoder().encode(offer).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        #expect(OrcaPairingOffer(link: "orca://pair?code=\(code)") == offer)
        #expect(OrcaPairingOffer(link: "#\(code)") == offer)
        #expect(OrcaPairingOffer(link: "nonsense") == nil)
    }
}
