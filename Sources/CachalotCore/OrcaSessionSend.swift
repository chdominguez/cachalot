import CryptoKit
import Foundation

/// Builds `agentSession.send` requests the way Orca's own clients do
/// (`shared/agent-session/requests/structured-agent-session-send-mutation.js`).
public enum OrcaSessionSend {
    /// Orca's message body for plain text from the owner.
    public static func body(text: String) -> [String: Any] {
        ["kind": "message", "role": "user", "blocks": [["type": "text", "text": trimEnd(text)]]]
    }

    /// `<13-digit epoch ms>-<32 lowercase hex>`, unique per operation.
    public static func operationId(now: Date = Date(), uuid: UUID = UUID()) -> String {
        "\(Int64(now.timeIntervalSince1970 * 1000))-\(uuid.uuidString.replacingOccurrences(of: "-", with: "").lowercased())"
    }

    public static func params(sessionId: String, text: String, fence: Int?, operationId: String = operationId()) -> [String: Any] {
        let body = body(text: text)
        var envelope: [String: Any] = [
            "sessionId": sessionId,
            "clientOperationId": operationId,
            "payloadFingerprint": fingerprint(sessionId: sessionId, fields: ["body": body]),
        ]
        if let fence, fence > 0 { envelope["expectedRuntimeFence"] = fence }
        return ["envelope": envelope, "body": body]
    }

    public static func fingerprint(sessionId: String, fields: [String: Any]) -> String {
        let canonical = canonicalJSON(["method": "agentSession.send", "sessionId": sessionId, "fields": fields])
        return Array(SHA256.hash(data: Array(canonical.utf8))).hex
    }

    /// JSON with recursively sorted keys and JavaScript `JSON.stringify` string escaping.
    public static func canonicalJSON(_ value: Any?) -> String {
        switch value {
        case nil, is NSNull: return "null"
        case let b as Bool: return b ? "true" : "false"
        case let i as Int: return String(i)
        case let d as Double: return d == d.rounded() && abs(d) < 1e15 ? String(Int64(d)) : String(d)
        case let s as String: return jsString(s)
        case let a as [Any]: return "[" + a.map(canonicalJSON).joined(separator: ",") + "]"
        case let o as [String: Any]:
            // JS sorts by UTF-16 code units.
            let keys = o.keys.sorted { Array($0.utf16).lexicographicallyPrecedes(Array($1.utf16)) }
            return "{" + keys.map { jsString($0) + ":" + canonicalJSON(o[$0]) }.joined(separator: ",") + "}"
        default: return "null"
        }
    }

    static func jsString(_ s: String) -> String {
        var out = "\""
        for u in s.unicodeScalars {
            switch u {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\u{08}": out += "\\b"
            case "\u{0C}": out += "\\f"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case let c where c.value < 0x20: out += String(format: "\\u%04x", c.value)
            default: out.unicodeScalars.append(u)
            }
        }
        return out + "\""
    }

    static func trimEnd(_ s: String) -> String {
        var t = s
        while let last = t.last, last.isWhitespace { t.removeLast() }
        return t
    }
}
