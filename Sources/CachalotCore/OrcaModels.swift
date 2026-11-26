import Foundation

/// Decodable shapes of the `orca … --json` commands the app uses.
/// Only the fields we read are declared; Orca adds fields freely.
public enum Orca {
    public struct Envelope<Result: Decodable>: Decodable {
        public var ok: Bool
        public var result: Result?
        public var error: APIError?
    }

    public struct APIError: Decodable, Error, Equatable {
        public var code: String
        public var message: String
    }

    // orca environment list --json
    public struct Environments: Decodable { public var environments: [Environment] }
    public struct Environment: Decodable, Equatable, Hashable, Identifiable, Sendable {
        public var id: String
        public var name: String
        public var endpoints: [Endpoint]
        public struct Endpoint: Decodable, Equatable, Hashable, Sendable {
            public var kind: String
            public var endpoint: String
        }

        /// The host of the server's runtime endpoint, e.g. `100.64.0.7`.
        public var host: String? {
            endpoints.lazy.compactMap { URL(string: $0.endpoint)?.host }.first
        }
    }

    // orca bot list --json
    public struct Bots: Decodable { public var bots: [Bot] }
    public struct Bot: Decodable, Equatable, Hashable, Identifiable, Sendable {
        public var id: String
        public var name: String
        public var paused: Bool?
        public var specialty: String?
    }

    // orca bot chats --bot <name> --json
    public struct BotChats: Decodable { public var bot: String; public var chats: [BotChat] }
    public struct BotChat: Decodable, Equatable, Sendable {
        public var id: String
        public var title: String
        public var lastActivityAt: Double?
        public var home: Bool?
        public var closed: Bool?
    }

    // orca agent read <id> --json
    public struct Transcript: Decodable, Sendable {
        public var orcaSessionId: String
        public var entries: [Entry]
        /// The latest turn's state: "working" while the agent is still replying.
        public var state: String?
        public struct Entry: Decodable, Equatable, Sendable {
            public var kind: String
            public var role: String?
            public var text: String?
        }

        public var lastUserMessage: String? {
            entries.last { $0.kind == "message" && $0.role == "user" }?.text
        }
    }

    /// Picks the chat the app should talk to: the open Home Chat, else the most recently
    /// active open chat. A preferred title (from settings) wins when it matches.
    public static func pickChat(_ chats: [BotChat], preferredTitle: String? = nil) -> BotChat? {
        let open = chats.filter { $0.closed != true }
        if let title = preferredTitle?.trimmingCharacters(in: .whitespaces), !title.isEmpty,
           let match = open.first(where: { $0.title.localizedCaseInsensitiveCompare(title) == .orderedSame }) {
            return match
        }
        if let home = open.first(where: { $0.home == true }) { return home }
        return open.max { ($0.lastActivityAt ?? 0) < ($1.lastActivityAt ?? 0) }
    }

    /// Compares what we sent with what the chat recorded, ignoring whitespace differences
    /// that the composer may introduce.
    public static func sameMessage(_ a: String, _ b: String) -> Bool {
        func norm(_ s: String) -> String {
            s.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        return norm(a) == norm(b)
    }

    /// Default voice-server URL for an Orca server: same host, port 6790.
    public static func defaultVoiceURL(for environment: Environment) -> URL? {
        guard let host = environment.host else { return nil }
        return URL(string: "http://\(host):6790")
    }
}
