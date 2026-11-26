import CryptoKit
import Foundation

/// Orca's end-to-end encryption for runtime connections ("orca-mobile-e2ee" v2), as used by
/// Orca Mobile. Mirrors `shared/remote-runtime/e2ee/mobile-e2ee-v2-*.js` in the Orca app.
///
/// 1. Client sends a plaintext `e2ee_hello` with a fresh X25519 key and nonce.
/// 2. Server answers `e2ee_ready` with its (pinned) key and nonce.
/// 3. Both derive per-direction keys from `box.before` + HKDF over a transcript of the handshake.
/// 4. Every later frame is `nonce || secretbox(header || payload)` with strict per-direction counters.
public enum OrcaE2EE {
    public enum Failure: Error, Equatable {
        case badReady(String), pinnedKeyMismatch, badFrame
    }

    public struct Context: Equatable, Sendable {
        public var transport = "direct"
        public var relayHostId: String?
        public init(transport: String = "direct", relayHostId: String? = nil) {
            self.transport = transport; self.relayHostId = relayHostId
        }

        var json: [String: Any] {
            var c: [String: Any] = ["protocol": "orca-mobile-e2ee", "initiator": "mobile", "responder": "desktop", "transport": transport]
            if let relayHostId { c["relayHostId"] = relayHostId }
            return c
        }
    }

    public struct Hello: Sendable {
        public let clientPublicKey: [UInt8]
        public let clientNonce: [UInt8]
        public let context: Context

        public init(clientPublicKey: [UInt8], clientNonce: [UInt8], context: Context) {
            self.clientPublicKey = clientPublicKey; self.clientNonce = clientNonce; self.context = context
        }

        public var json: [String: Any] {
            [
                "type": "e2ee_hello", "v": 2,
                "clientPublicKeyB64": Data(clientPublicKey).base64EncodedString(),
                "clientNonceB64": Data(clientNonce).base64EncodedString(),
                "capabilities": ["framing": [2], "payloadKinds": ["text", "binary"]],
                "context": context.json,
            ]
        }
    }

    public struct Ready: Sendable {
        public let desktopPublicKey: [UInt8]
        public let clientNonce: [UInt8]
        public let desktopNonce: [UInt8]
        public let context: Context

        public init(desktopPublicKey: [UInt8], clientNonce: [UInt8], desktopNonce: [UInt8], context: Context) {
            self.desktopPublicKey = desktopPublicKey; self.clientNonce = clientNonce
            self.desktopNonce = desktopNonce; self.context = context
        }

        /// Validates the server's `e2ee_ready` exactly as Orca does.
        public init(json: [String: Any], hello: Hello) throws {
            let keys = Set(json.keys)
            guard keys == ["type", "v", "desktopPublicKeyB64", "clientNonceB64", "desktopNonceB64", "selection", "context"],
                  json["type"] as? String == "e2ee_ready", (json["v"] as? Int) == 2
            else { throw Failure.badReady("unexpected fields: \(keys.sorted())") }
            guard let sel = json["selection"] as? [String: Any], (sel["framing"] as? Int) == 2,
                  (sel["payloadKinds"] as? [String]) == ["text", "binary"]
            else { throw Failure.badReady("selection") }
            guard let ctx = json["context"] as? [String: Any], ctx["protocol"] as? String == "orca-mobile-e2ee",
                  ctx["initiator"] as? String == "mobile", ctx["responder"] as? String == "desktop",
                  let transport = ctx["transport"] as? String, transport == hello.context.transport,
                  ctx["relayHostId"] as? String == hello.context.relayHostId
            else { throw Failure.badReady("context") }
            guard let pk = OrcaE2EE.base64(json["desktopPublicKeyB64"], count: 32),
                  let cn = OrcaE2EE.base64(json["clientNonceB64"], count: 32), cn == hello.clientNonce,
                  let dn = OrcaE2EE.base64(json["desktopNonceB64"], count: 32)
            else { throw Failure.badReady("keys") }
            self.init(desktopPublicKey: pk, clientNonce: cn, desktopNonce: dn, context: hello.context)
        }
    }

    public struct Keys: Equatable, Sendable {
        public let mobileToDesktop: [UInt8]
        public let desktopToMobile: [UInt8]
        public let sessionId: [UInt8]
        public let transcriptHash: [UInt8]
    }

    // MARK: Transcript and key schedule

    public static func transcript(hello: Hello, ready: Ready) -> [UInt8] {
        func u32(_ v: Int) -> [UInt8] { withUnsafeBytes(of: UInt32(v).bigEndian, Array.init) }
        func utf8(_ s: String) -> [UInt8] { Array(s.utf8) }
        func strings(_ list: [String]) -> [UInt8] { u32(list.count) + list.flatMap { u32(utf8($0).count) + utf8($0) } }
        let h = hello.context, r = ready.context
        let fields: [(String, [UInt8])] = [
            ("domain", utf8("orca-mobile-e2ee/v2/transcript")),
            ("mobile-to-desktop.type", utf8("e2ee_hello")),
            ("mobile-to-desktop.version", u32(2)),
            ("mobile-to-desktop.client-public-key", hello.clientPublicKey),
            ("mobile-to-desktop.client-nonce", hello.clientNonce),
            ("mobile-to-desktop.capabilities.framing", u32(1) + u32(2)),
            ("mobile-to-desktop.capabilities.payload-kinds", strings(["text", "binary"])),
            ("mobile-to-desktop.context.protocol", utf8("orca-mobile-e2ee")),
            ("mobile-to-desktop.context.initiator", utf8("mobile")),
            ("mobile-to-desktop.context.responder", utf8("desktop")),
            ("mobile-to-desktop.context.transport", utf8(h.transport)),
            ("mobile-to-desktop.context.relay-host-id", utf8(h.relayHostId ?? "")),
            ("desktop-to-mobile.type", utf8("e2ee_ready")),
            ("desktop-to-mobile.version", u32(2)),
            ("desktop-to-mobile.desktop-public-key", ready.desktopPublicKey),
            ("desktop-to-mobile.client-nonce-echo", hello.clientNonce),
            ("desktop-to-mobile.desktop-nonce", ready.desktopNonce),
            ("desktop-to-mobile.selection.framing", u32(2)),
            ("desktop-to-mobile.selection.payload-kinds", strings(["text", "binary"])),
            ("desktop-to-mobile.context.protocol", utf8("orca-mobile-e2ee")),
            ("desktop-to-mobile.context.initiator", utf8("mobile")),
            ("desktop-to-mobile.context.responder", utf8("desktop")),
            ("desktop-to-mobile.context.transport", utf8(r.transport)),
            ("desktop-to-mobile.context.relay-host-id", utf8(r.relayHostId ?? "")),
        ]
        return fields.flatMap { name, value in u32(utf8(name).count) + utf8(name) + u32(value.count) + value }
    }

    public static func deriveKeys(sharedSecret: [UInt8], hello: Hello, ready: Ready) -> Keys {
        let transcriptHash = Array(SHA256.hash(data: transcript(hello: hello, ready: ready)))
        let salt = Array(SHA256.hash(data: Array("orca-mobile-e2ee/v2/salt\0".utf8) + hello.clientNonce + ready.desktopNonce))
        let info = Array("orca-mobile-e2ee/v2/session\0".utf8) + transcriptHash
        let okm = HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: sharedSecret), salt: salt, info: info, outputByteCount: 96)
        let bytes = okm.withUnsafeBytes { Array($0) }
        return Keys(mobileToDesktop: Array(bytes[0..<32]), desktopToMobile: Array(bytes[32..<64]),
                    sessionId: Array(bytes[64..<96]), transcriptHash: transcriptHash)
    }

    /// `nacl.box.before(serverPublic, clientSecret)`: X25519 then HSalsa20.
    public static func sharedSecret(clientKey: Curve25519.KeyAgreement.PrivateKey, serverPublic: [UInt8]) throws -> [UInt8] {
        let pub = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: serverPublic)
        let point = try clientKey.sharedSecretFromKeyAgreement(with: pub).withUnsafeBytes { Array($0) }
        return NaCl.boxBeforeNM(x25519Shared: point)
    }

    // MARK: Frames

    public enum Direction: UInt8, Sendable { case mobileToDesktop = 0, desktopToMobile = 1 }
    public enum Kind: UInt8, Sendable { case text = 0, binary = 1 }

    static func nonce(sessionId: [UInt8], direction: Direction, kind: Kind, counter: UInt64) -> [UInt8] {
        Array(sessionId[0..<12]) + [2, direction.rawValue, kind.rawValue, 0] + withUnsafeBytes(of: counter.bigEndian, Array.init)
    }

    static func header(sessionId: [UInt8], direction: Direction, kind: Kind, counter: UInt64) -> [UInt8] {
        sessionId + [direction.rawValue, kind.rawValue] + withUnsafeBytes(of: counter.bigEndian, Array.init)
    }

    public static func seal(_ payload: [UInt8], key: [UInt8], sessionId: [UInt8], direction: Direction, kind: Kind, counter: UInt64) throws -> [UInt8] {
        let n = nonce(sessionId: sessionId, direction: direction, kind: kind, counter: counter)
        return n + (try NaCl.secretbox(header(sessionId: sessionId, direction: direction, kind: kind, counter: counter) + payload, nonce: n, key: key))
    }

    public static func open(_ frame: [UInt8], key: [UInt8], sessionId: [UInt8], direction: Direction, kind: Kind, counter: UInt64) throws -> [UInt8] {
        let headerLength = 42
        guard frame.count >= NaCl.nonceLength + NaCl.macLength + headerLength else { throw Failure.badFrame }
        let n = nonce(sessionId: sessionId, direction: direction, kind: kind, counter: counter)
        guard Array(frame[0..<24]) == n else { throw Failure.badFrame }
        let plain = try NaCl.secretboxOpen(Array(frame[24...]), nonce: n, key: key)
        guard Array(plain[0..<headerLength]) == header(sessionId: sessionId, direction: direction, kind: kind, counter: counter)
        else { throw Failure.badFrame }
        return Array(plain[headerLength...])
    }

    /// Canonical standard base64 of exactly `count` bytes (Orca rejects anything else).
    public static func base64(_ value: Any?, count: Int) -> [UInt8]? {
        guard let s = value as? String, s.count == (count + 2) / 3 * 4,
              let d = Data(base64Encoded: s), d.count == count, d.base64EncodedString() == s else { return nil }
        return Array(d)
    }
}

/// An `orca://pair?code=…` link: where the server is, its pinned key, and a device token.
public struct OrcaPairingOffer: Codable, Equatable, Sendable {
    public var v: Int
    public var endpoint: String
    public var deviceToken: String
    public var publicKeyB64: String
    public var pairedDeviceId: String?
    public var scope: String?

    public init(endpoint: String, deviceToken: String, publicKeyB64: String) {
        v = 2; self.endpoint = endpoint; self.deviceToken = deviceToken; self.publicKeyB64 = publicKeyB64
    }

    /// Accepts the full link, a `#code` fragment, or the bare base64url code.
    public init?(link: String) {
        var code = link.trimmingCharacters(in: .whitespacesAndNewlines)
        if let comps = URLComponents(string: code), let q = comps.queryItems?.first(where: { $0.name == "code" })?.value {
            code = q
        } else if let hash = code.firstIndex(of: "#") {
            code = String(code[code.index(after: hash)...])
        }
        var b64 = code.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b64.count % 4 != 0 { b64 += "=" }
        guard let data = Data(base64Encoded: b64),
              let offer = try? JSONDecoder().decode(OrcaPairingOffer.self, from: data),
              offer.endpoint.hasPrefix("ws"), !offer.deviceToken.isEmpty, offer.publicKeyB64.count == 44
        else { return nil }
        self = offer
    }

    public var publicKey: [UInt8]? { OrcaE2EE.base64(publicKeyB64, count: 32) }
}
