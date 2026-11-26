import CachalotCore
import Foundation

/// The handful of Orca runtime calls Cachalot needs, over the direct encrypted connection.
/// Reconnects on demand, so callers never deal with dropped sockets.
public actor OrcaDirect {
    public private(set) var credentials: OrcaRuntimeClient.Credentials
    private var client: OrcaRuntimeClient?
    private let log: @Sendable (String) -> Void

    public init(credentials: OrcaRuntimeClient.Credentials, log: @escaping @Sendable (String) -> Void = { Log.write($0) }) {
        self.credentials = credentials
        self.log = log
    }

    private func connected() async throws -> OrcaRuntimeClient {
        if let client, await client.isConnected { return client }
        let c = OrcaRuntimeClient(credentials: credentials, log: log)
        try await c.connect()
        client = c
        return c
    }

    private func call(_ method: String, _ params: [String: Any] = [:], timeout: Double = 30) async throws -> Any {
        do {
            return try await connected().call(method, params, timeout: timeout)
        } catch OrcaRuntimeClient.Failure.notConnected, OrcaRuntimeClient.Failure.closed {
            client = nil // one retry on a fresh socket
            return try await connected().call(method, params, timeout: timeout)
        }
    }

    public func disconnect() async {
        await client?.disconnect()
        client = nil
    }

    // MARK: Bots and chats

    public func bots() async throws -> [Orca.Bot] {
        let result = try await call("bots.list")
        return try Self.decode(Orca.Bots.self, from: result).bots
    }

    public func chats(botId: String) async throws -> [Orca.BotChat] {
        try Self.decode(Orca.BotChats.self, from: try await call("bots.chats", ["botId": botId])).chats
    }

    public func read(chatID: String, limit: Int = 30) async throws -> Orca.Transcript {
        try Self.decode(Orca.Transcript.self, from: try await call("agent.read", ["id": "orca_session_id:\(chatID)", "limit": limit]))
    }

    /// Posts `text` into the chat as the owner (exactly like typing it in Orca).
    public func send(_ text: String, chatID: String) async throws {
        let c = try await connected()
        // The session's current fence comes with the subscription snapshot.
        var fence: Int?
        if let (id, events) = try? await c.subscribe("agentSession.subscribe", ["sessionId": chatID]) {
            fence = try? await Self.firstFence(events)
            await c.endSubscription(id)
            _ = try? await c.call("agentSession.unsubscribe", ["sessionId": chatID], timeout: 5)
        }
        let result = try await call("agentSession.send", OrcaSessionSend.params(sessionId: chatID, text: text, fence: fence), timeout: 130)
        if let r = result as? [String: Any], r["ok"] as? Bool == false {
            let code = (r["refusal"] as? [String: Any])?["code"] as? String ?? "refused"
            throw OrcaRuntimeClient.Failure.rpc(code: code, message: "Orca didn't accept the message")
        }
    }

    private static func firstFence(_ events: AsyncThrowingStream<Any, Error>) async throws -> Int? {
        for try await event in events {
            let e = event as? [String: Any] ?? [:]
            return e["fence"] as? Int
        }
        return nil
    }

    // MARK: Pairing

    /// Signs in with a pairing link and, if the server supports it, swaps the link's token for
    /// one only this device knows (the server keeps honouring the link until that succeeds).
    public static func pair(with offer: OrcaPairingOffer, log: @escaping @Sendable (String) -> Void = { Log.write($0) }) async throws -> OrcaRuntimeClient.Credentials {
        let original = OrcaRuntimeClient.Credentials(endpoint: offer.endpoint, deviceToken: offer.deviceToken, publicKeyB64: offer.publicKeyB64)
        let first = OrcaRuntimeClient(credentials: original, log: log)
        try await first.connect()
        let status = try await first.call("status.get") as? [String: Any]
        let capabilities = status?["capabilities"] as? [String] ?? []
        guard capabilities.contains("pairing.ticket-exchange.v1") else {
            await first.disconnect()
            return original
        }
        var bytes = [UInt8](repeating: 0, count: 24)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let newToken = bytes.hex
        do {
            _ = try await first.call("pairing.exchangeTicket", ["deviceToken": newToken], timeout: 10)
        } catch {
            log("pairing: token exchange refused (\(error.localizedDescription)); keeping the link's token")
            await first.disconnect()
            return original
        }
        await first.disconnect()
        let exchanged = OrcaRuntimeClient.Credentials(endpoint: offer.endpoint, deviceToken: newToken, publicKeyB64: offer.publicKeyB64)
        // Sign in once with the new token so the server retires the link.
        let second = OrcaRuntimeClient(credentials: exchanged, log: log)
        try? await second.connect()
        _ = try? await second.call("status.get", timeout: 10)
        await second.disconnect()
        return exchanged
    }

    static func decode<T: Decodable>(_ type: T.Type, from value: Any) throws -> T {
        let data = try JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed])
        return try JSONDecoder().decode(T.self, from: data)
    }
}
