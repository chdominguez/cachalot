// Development tool: talks to an Orca server directly (E2EE WebSocket), using the pairing that
// the Orca desktop app on this Mac already has. Read-only unless you pass `send`.
//   swift run cachalot-probe [environment-name]              status, bots, chats, last messages
//   swift run cachalot-probe <environment-name> send <text>  post <text> to the first bot's Home chat
import CachalotCore
import CachalotKit
import Foundation

func loadCredentials(_ name: String?) throws -> OrcaRuntimeClient.Credentials {
    let url = FileManager.default.homeDirectoryForCurrentUser
        .appending(path: "Library/Application Support/orca/orca-environments.json")
    let root = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
    let envs = root["environments"] as! [[String: Any]]
    let env = envs.first { name == nil || ($0["name"] as? String) == name } ?? envs[0]
    let ep = (env["endpoints"] as! [[String: Any]])[0]
    print("environment: \(env["name"] ?? "?") \(ep["endpoint"] ?? "")")
    return .init(endpoint: ep["endpoint"] as! String, deviceToken: ep["deviceToken"] as! String, publicKeyB64: ep["publicKeyB64"] as! String)
}

func json(_ v: Any) -> String {
    (try? String(decoding: JSONSerialization.data(withJSONObject: v, options: [.sortedKeys, .fragmentsAllowed]), as: UTF8.self)) ?? "\(v)"
}

setvbuf(stdout, nil, _IONBF, 0)
let args = Array(CommandLine.arguments.dropFirst())
let client = OrcaRuntimeClient(credentials: try loadCredentials(args.first)) { print("  log:", $0) }
let t0 = Date()
try await client.connect()
print("connected + authenticated in \(Int(Date().timeIntervalSince(t0) * 1000)) ms")

let status = try await client.call("status.get") as? [String: Any] ?? [:]
print("status:", json(status.filter { ["runtimeProtocolVersion", "minCompatibleRuntimeClientVersion", "version", "runtimeId"].contains($0.key) }))

let bots = ((try await client.call("bots.list") as? [String: Any])?["bots"] as? [[String: Any]]) ?? []
print("bots:", bots.map { "\($0["name"] ?? "?") (\($0["id"] ?? ""))" })
guard let bot = bots.first, let botId = bot["id"] as? String else { exit(0) }

let chats = ((try await client.call("bots.chats", ["botId": botId]) as? [String: Any])?["chats"] as? [[String: Any]]) ?? []
print("chats:", chats.map { "\($0["title"] ?? "?") home=\($0["home"] ?? false) id=\($0["id"] ?? "")" })
guard let home = chats.first(where: { $0["home"] as? Bool == true }) ?? chats.first, let chatId = home["id"] as? String else { exit(0) }

let t1 = Date()
let read = try await client.call("agent.read", ["id": "orca_session_id:\(chatId)", "limit": 3]) as? [String: Any] ?? [:]
print("agent.read in \(Int(Date().timeIntervalSince(t1) * 1000)) ms, state:", read["state"] ?? "?")
for e in (read["entries"] as? [[String: Any]]) ?? [] {
    print("  \(e["role"] ?? e["kind"] ?? "?"): \(String(describing: e["text"] ?? e["name"] ?? "").prefix(80))")
}

if args.count >= 3, args[1] == "send" {
    let text = args[2...].joined(separator: " ")
    let (subId, events) = try await client.subscribe("agentSession.subscribe", ["sessionId": chatId])
    var fence: Int?
    for try await ev in events {
        let e = ev as? [String: Any] ?? [:]
        print("subscribe event:", e["type"] ?? "?", "fence:", e["fence"] ?? "nil")
        fence = (e["fence"] as? Int) ?? (e["fence"] as? [String: Any])?["value"] as? Int
        break
    }
    let params = OrcaSessionSend.params(sessionId: chatId, text: text, fence: fence)
    let result = try await client.call("agentSession.send", params, timeout: 130)
    print("send result:", json(result).prefix(400))
    await client.endSubscription(subId)
}
await client.disconnect()
