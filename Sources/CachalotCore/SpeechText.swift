import Foundation

/// Turns an agent's Markdown reply into text worth saying out loud, in speakable pieces.
public enum SpeechText {
    /// Drops what doesn't make sense spoken: code blocks, URLs, tables, Markdown markup.
    public static func clean(_ markdown: String) -> String {
        var s = markdown
        // Fenced code blocks: say nothing (the reader can look at the chat).
        s = s.replacing(/```[\s\S]*?(```|$)/, with: " ")
        // Links: keep the label.
        s = s.replacing(/!?\[([^\]]*)\]\([^)]*\)/) { String($0.output.1) }
        // Bare URLs.
        s = s.replacing(/https?:\/\/\S+/, with: "")
        // Inline code: keep the words.
        s = s.replacing(/`([^`]*)`/) { String($0.output.1) }
        var lines: [String] = []
        for raw in s.split(separator: "\n", omittingEmptySubsequences: false) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("|") || line.allSatisfy({ "-|: ".contains($0) }) && !line.isEmpty { continue } // tables, rules
            line = line.replacing(/^#{1,6}\s*/, with: "")
            line = line.replacing(/^>\s?/, with: "")
            line = line.replacing(/^([-*+]|\d+\.)\s+/, with: "")
            lines.append(line)
        }
        s = lines.joined(separator: "\n")
        s = s.replacing(/(\*\*|__|\*|~~)/, with: "")
        // Paragraph breaks become sentence breaks so a heading doesn't run into the next line.
        s = s.replacing(/([^.!?:;\n])\n+/) { "\($0.output.1). " }
        s = s.replacing(/\s+/, with: " ")
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Splits into sentences, merging very short ones so synthesis has enough context
    /// and the first piece is still small enough to start speaking quickly.
    public static func sentences(_ text: String, minLength: Int = 24) -> [String] {
        var out: [String] = []
        var current = ""
        var chars = Array(text)
        var i = 0
        chars.append(" ")
        while i < chars.count - 1 {
            let c = chars[i]
            current.append(c)
            let isEnd = ".!?…".contains(c) && (chars[i + 1] == " " || chars[i + 1] == "\n")
            if isEnd {
                let piece = current.trimmingCharacters(in: .whitespaces)
                if piece.count >= minLength || out.isEmpty && piece.count >= 8 {
                    out.append(piece); current = ""
                }
            }
            i += 1
        }
        let rest = current.trimmingCharacters(in: .whitespaces)
        if !rest.isEmpty {
            if rest.count < minLength / 2, let last = out.popLast() { out.append(last + " " + rest) } else { out.append(rest) }
        }
        return out
    }
}

/// Finds the assistant messages in a chat that haven't been spoken yet.
///
/// Orca's transcript entries have no ids, so each message is keyed by its text and the user
/// message it answers; the same "Done." in two different turns is still spoken twice.
public struct ReplyTracker: Sendable {
    public struct Entry: Equatable, Sendable {
        public var role: String
        public var text: String
        public init(role: String, text: String) { self.role = role; self.text = text }
    }

    private var seen: [String] = []
    private var primed = false

    public init() {}

    /// Returns new assistant messages, oldest first. The first call only records history.
    public mutating func newReplies(in entries: [Entry]) -> [String] {
        var fresh: [String] = []
        var lastUser: String?
        var countInTurn: [String: Int] = [:]
        for e in entries {
            if e.role == "user" { lastUser = e.text; countInTurn = [:]; continue }
            // Replies before the first user message in the window have lost their anchor.
            guard e.role == "assistant", !e.text.isEmpty, let lastUser else { continue }
            let n = countInTurn[e.text, default: 0]
            countInTurn[e.text] = n + 1
            let key = "\(lastUser.hashValue)|\(e.text.hashValue)|\(n)"
            if !seen.contains(key) {
                seen.append(key)
                if primed { fresh.append(e.text) }
            }
        }
        if seen.count > 500 { seen.removeFirst(seen.count - 500) }
        primed = true
        return fresh
    }

    /// Forget history, e.g. after switching chats.
    public mutating func reset() { self = ReplyTracker() }
}
