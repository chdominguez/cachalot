import Foundation

/// Fixes agent names the recognizer mishears ("Gordi" → "Coordi").
/// A word is replaced when it is within a small edit distance of a known name.
public enum NameCorrector {
    public static func correct(_ text: String, names: [String]) -> String {
        let candidates = names.filter { $0.count >= 5 }
        guard !candidates.isEmpty else { return text }
        var result = ""
        var word = ""
        func flush() {
            guard !word.isEmpty else { return }
            result += replacement(for: word, in: candidates) ?? word
            word = ""
        }
        for ch in text {
            if ch.isLetter { word.append(ch) } else { flush(); result.append(ch) }
        }
        flush()
        return result
    }

    static func replacement(for word: String, in names: [String]) -> String? {
        let w = word.lowercased()
        var best: (String, Int)?
        for name in names {
            let n = name.lowercased()
            if w == n { return name }
            // "Coordina" is a word that starts with the name, not a mishearing of it.
            guard abs(w.count - n.count) <= 2, !w.hasPrefix(n) else { continue }
            let d = distance(w, n)
            if d <= max(1, n.count / 3), d < (best?.1 ?? .max) { best = (name, d) }
        }
        return best?.0
    }

    static func distance(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        var prev = Array(0...b.count)
        for i in 1...max(a.count, 1) where !a.isEmpty {
            var cur = [i] + Array(repeating: 0, count: b.count)
            for j in 1...max(b.count, 1) where !b.isEmpty {
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            prev = cur
        }
        return a.isEmpty ? b.count : prev[b.count]
    }
}
