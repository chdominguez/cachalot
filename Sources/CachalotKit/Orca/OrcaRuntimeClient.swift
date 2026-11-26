import CachalotCore
import CryptoKit
import Foundation

/// A direct, end-to-end encrypted connection to an Orca runtime server: what Orca Mobile does.
///
/// One WebSocket carries many requests, matched by `id`. Subscriptions keep receiving frames
/// with their request's `id`. Every frame after the handshake is sealed with `OrcaE2EE`.
public actor OrcaRuntimeClient {
    public enum Failure: LocalizedError {
        case notConnected, handshake(String), unauthorized(String), rpc(code: String, message: String), closed, timeout

        public var errorDescription: String? {
            switch self {
            case .notConnected: "Not connected to the Orca server"
            case .handshake(let s): "Encryption handshake failed: \(s)"
            case .unauthorized(let s): "The Orca server refused this device (\(s)). Pair again."
            case .rpc(let code, let message): "\(message) (\(code))"
            case .closed: "Connection closed"
            case .timeout: "The Orca server didn't answer in time"
            }
        }
    }

    public struct Credentials: Codable, Equatable, Sendable {
        public var endpoint: String
        public var deviceToken: String
        public var publicKeyB64: String
        public init(endpoint: String, deviceToken: String, publicKeyB64: String) {
            self.endpoint = endpoint; self.deviceToken = deviceToken; self.publicKeyB64 = publicKeyB64
        }
    }

    private let credentials: Credentials
    private var task: URLSessionWebSocketTask?
    private var keys: OrcaE2EE.Keys?
    private var sendCounter: UInt64 = 0
    private var receiveCounter: UInt64 = 0
    private var pending: [String: CheckedContinuation<Any, Error>] = [:]
    private var streams: [String: AsyncThrowingStream<Any, Error>.Continuation] = [:]
    private var receiveLoop: Task<Void, Never>?
    private var pingLoop: Task<Void, Never>?
    public private(set) var isConnected = false
    private let log: @Sendable (String) -> Void
    /// Called once when the connection drops after being established.
    private var onClose: (@Sendable (Error?) -> Void)?

    static let clientCapabilities = ["agent-session.structured.v1", "agent-session.structured.claude.v1"]

    public init(credentials: Credentials, log: @escaping @Sendable (String) -> Void = { print($0) }) {
        self.credentials = credentials
        self.log = log
    }

    public func setOnClose(_ handler: @escaping @Sendable (Error?) -> Void) { onClose = handler }

    // MARK: Connection

    public func connect() async throws {
        guard !isConnected else { return }
        guard let url = URL(string: credentials.endpoint),
              let pinned = OrcaE2EE.base64(credentials.publicKeyB64, count: 32) else {
            throw Failure.handshake("bad server address or key")
        }
        let task = URLSession.shared.webSocketTask(with: url)
        task.maximumMessageSize = 8 << 20
        self.task = task
        task.resume()

        // 1. hello → ready (plaintext)
        let secret = Curve25519.KeyAgreement.PrivateKey()
        var nonce = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, 32, &nonce)
        let hello = OrcaE2EE.Hello(clientPublicKey: Array(secret.publicKey.rawRepresentation), clientNonce: nonce, context: .init())
        try await task.send(.string(try Self.jsonString(hello.json)))
        let readyText = try await withTimeout(10) { try await task.receive() }
        guard case .string(let readyString) = readyText,
              let readyJSON = try JSONSerialization.jsonObject(with: Data(readyString.utf8)) as? [String: Any]
        else { throw Failure.handshake("unexpected reply") }
        if readyJSON["type"] as? String == "e2ee_error" { throw Failure.handshake("\(readyJSON["error"] ?? "")") }
        let ready = try OrcaE2EE.Ready(json: readyJSON, hello: hello)
        guard ready.desktopPublicKey == pinned else { throw Failure.handshake("server key doesn't match the pairing") }

        // 2. keys
        let shared = try OrcaE2EE.sharedSecret(clientKey: secret, serverPublic: ready.desktopPublicKey)
        keys = OrcaE2EE.deriveKeys(sharedSecret: shared, hello: hello, ready: ready)
        sendCounter = 0; receiveCounter = 0

        // 3. sealed auth
        try await sendSealed([
            "type": "e2ee_auth", "v": 2,
            "transcriptHashB64": Data(keys!.transcriptHash).base64EncodedString(),
            "deviceToken": credentials.deviceToken,
            // Structured chat sessions (bot chats, Claude chats) are only served to clients that say so.
            "clientCapabilities": Self.clientCapabilities,
        ])
        let reply = try await withTimeout(10) { try await self.receiveSealed() }
        guard reply["type"] as? String == "e2ee_authenticated" else {
            let code = (reply["error"] as? [String: Any])?["code"] as? String ?? "\(reply)"
            throw Failure.unauthorized(code)
        }
        isConnected = true
        log("orca: connected to \(url.host ?? "?")")
        receiveLoop = Task { await self.runReceiveLoop() }
        pingLoop = Task { await self.runPings() }
    }

    public func disconnect() {
        close(nil)
    }

    private func close(_ error: Error?) {
        let was = isConnected
        isConnected = false
        receiveLoop?.cancel(); pingLoop?.cancel()
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
        for (_, c) in pending { c.resume(throwing: error ?? Failure.closed) }
        pending.removeAll()
        for (_, s) in streams { s.finish(throwing: error ?? Failure.closed) }
        streams.removeAll()
        if was { onClose?(error) }
    }

    // MARK: RPC

    /// Sends a request and returns its `result`.
    public func call(_ method: String, _ params: [String: Any] = [:], timeout: Double = 30) async throws -> Any {
        guard isConnected else { throw Failure.notConnected }
        let id = UUID().uuidString.lowercased()
        let request: [String: Any] = ["id": id, "deviceToken": credentials.deviceToken, "method": method, "params": params]
        let box = UncheckedBox(request)
        do {
            return try await withTimeout(timeout) {
                try await withCheckedThrowingContinuation { cont in
                    Task { await self.registerAndSend(id, box, cont) }
                }
            }
        } catch Failure.timeout {
            pending.removeValue(forKey: id)?.resume(throwing: Failure.timeout)
            throw Failure.timeout
        }
    }

    /// Registers before sending, so a fast reply can't arrive unclaimed.
    private func registerAndSend(_ id: String, _ request: UncheckedBox<[String: Any]>, _ cont: CheckedContinuation<Any, Error>) async {
        pending[id] = cont
        do { try await sendSealed(request.value) } catch { pending.removeValue(forKey: id)?.resume(throwing: error) }
    }

    /// Starts a subscription; each streamed `result` is yielded.
    public func subscribe(_ method: String, _ params: [String: Any]) async throws -> (id: String, events: AsyncThrowingStream<Any, Error>) {
        guard isConnected else { throw Failure.notConnected }
        let id = UUID().uuidString.lowercased()
        let (stream, cont) = AsyncThrowingStream<Any, Error>.makeStream()
        streams[id] = cont
        try await sendSealed(["id": id, "deviceToken": credentials.deviceToken, "method": method, "params": params])
        return (id, stream)
    }

    public func endSubscription(_ id: String) {
        streams.removeValue(forKey: id)?.finish()
    }

    // MARK: Frames

    private func sendSealed(_ object: [String: Any]) async throws {
        guard let task, let keys else { throw Failure.notConnected }
        let payload = Array(try Self.jsonString(object).utf8)
        let frame = try OrcaE2EE.seal(payload, key: keys.mobileToDesktop, sessionId: keys.sessionId,
                                      direction: .mobileToDesktop, kind: .text, counter: sendCounter)
        sendCounter += 1
        try await task.send(.string(Data(frame).base64EncodedString()))
    }

    private func receiveSealed() async throws -> [String: Any] {
        guard let task, let keys else { throw Failure.notConnected }
        while true {
            let message = try await task.receive()
            let frame: [UInt8], kind: OrcaE2EE.Kind
            switch message {
            case .string(let s):
                guard let d = Data(base64Encoded: s) else { throw Failure.handshake("bad frame encoding") }
                frame = Array(d); kind = .text
            case .data(let d):
                frame = Array(d); kind = .binary
            @unknown default:
                continue
            }
            let plain = try OrcaE2EE.open(frame, key: keys.desktopToMobile, sessionId: keys.sessionId,
                                          direction: .desktopToMobile, kind: kind, counter: receiveCounter)
            receiveCounter += 1
            guard kind == .text, let obj = try JSONSerialization.jsonObject(with: Data(plain)) as? [String: Any] else { continue }
            if obj["_keepalive"] != nil { continue }
            return obj
        }
    }

    private func runReceiveLoop() async {
        while !Task.isCancelled {
            do {
                let msg = try await receiveSealed()
                guard let id = msg["id"] as? String else { continue }
                let ok = msg["ok"] as? Bool ?? false
                let error: Error? = ok ? nil : {
                    let e = msg["error"] as? [String: Any]
                    return Failure.rpc(code: e?["code"] as? String ?? "error", message: e?["message"] as? String ?? "Request failed")
                }()
                if let stream = streams[id] {
                    if let error { stream.finish(throwing: error); streams[id] = nil } else { stream.yield(msg["result"] ?? NSNull()) }
                } else if let cont = pending.removeValue(forKey: id) {
                    if let error { cont.resume(throwing: error) } else { cont.resume(returning: msg["result"] ?? NSNull()) }
                }
            } catch {
                if !Task.isCancelled { log("orca: connection lost: \(error.localizedDescription)"); close(error) }
                return
            }
        }
    }

    private func runPings() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(10))
            guard let task, isConnected else { return }
            task.sendPing { _ in }
        }
    }

    private func withTimeout<T: Sendable>(_ seconds: Double, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await work() }
            group.addTask { try await Task.sleep(for: .seconds(seconds)); throw Failure.timeout }
            let value = try await group.next()!
            group.cancelAll()
            return value
        }
    }

    static func jsonString(_ object: Any) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes]), as: UTF8.self)
    }
}

struct UncheckedBox<T>: @unchecked Sendable { let value: T; init(_ v: T) { value = v } }
