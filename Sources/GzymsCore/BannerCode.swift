import Foundation

/// What `y` can copy from a banner: quoted or backticked text, `#` numbers, numbers, ids. Title, subtitle and body are
/// read as one text. Nothing inside an http(s) link counts (`BannerLink`). The order is by kind (backticks, quotes, `#`, numbers, ids), then by place in the text. At most
/// `max` codes, each one line of 1-64 characters, no repeats.
public enum BannerCode {
    public static let max = 5
    public static let maxLength = 64

    /// The kinds, most likely first; each kind is one or more patterns, its matches in text order. Group 1 is what
    /// gets copied.
    private static let kinds: [[NSRegularExpression]] = [
        ["`([^`\\n]+)`"],
        ["\"([^\"\\n]+)\"", "“([^”\\n]+)”", "„([^”“\\n]+)[”“]", "‘([^’\\n]+)’",
         // An apostrophe after a letter is part of a word (don't), not a quote.
         "(?<![\\p{L}\\p{N}])'([^'\\n]+)'(?![\\p{L}\\p{N}])"],
        ["(?<![\\p{L}\\p{N}&])(#\\d+)(?![\\p{L}\\p{N}])"],
        // Digit groups joined by . , - or a space before a group of three (482 913, 1 500,00).
        ["(?<![\\p{L}\\p{N}#.,_-])(\\d+(?:[.,-]\\d+|[ \\u00A0\\u202F]\\d{3}(?!\\d))*)(?!\\p{N})"],
        // Letters and digits with at least one of each (AB12CD, 3f404ca, a UUID).
        ["(?<![\\p{L}\\p{N}_-])((?=[A-Za-z0-9_-]*\\d)(?=[A-Za-z0-9_-]*[A-Za-z])[A-Za-z0-9][A-Za-z0-9_-]{5,})(?![\\p{L}\\p{N}_-])"],
    ].map { $0.map { try! NSRegularExpression(pattern: $0) } }
    private static let quoted = 2  // kinds before this one are quotes; text inside them is not searched again
    private static let numbers = 3
    private static let date = try! NSRegularExpression(pattern: "^(\\d{4}-\\d{1,2}-\\d{1,2}|\\d{1,2}[.-]\\d{1,2}[.-]\\d{2,4})$")

    public static func codes(_ n: GzymsNotification) -> [String] {
        codes(in: [n.title, n.subtitle, n.body].compactMap { $0 }.joined(separator: "\n"))
    }

    public static func codes(in text: String) -> [String] {
        let ns = text as NSString
        let all = NSRange(location: 0, length: ns.length)
        // Digits inside an id (the 123 of a UUID) are the id's, not a number of their own.
        let ids = kinds[kinds.count - 1][0].matches(in: text, range: all).map(\.range)
        // A link is for ⇧O, never a code: nothing inside it counts, its path and query neither (`?code=123456`).
        var found: [String] = [], covered = BannerLink.pattern.matches(in: text, range: all).map(\.range)
        for (i, kind) in kinds.enumerated() {
            for m in kind.flatMap({ $0.matches(in: text, range: all) }).sorted(by: { $0.range.location < $1.range.location }) {
                let r = m.range(at: 1)
                guard !(covered + (i == numbers ? ids : [])).contains(where: { NSIntersectionRange($0, r).length > 0 }) else { continue }
                if i < quoted { covered.append(m.range) }
                var s = ns.substring(with: r).trimmingCharacters(in: .whitespaces)
                if i == numbers {
                    guard s.filter(\.isNumber).count >= 3, date.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) == nil else { continue }
                    s.removeAll { $0 == " " || $0 == "\u{00A0}" || $0 == "\u{202F}" }
                }
                guard !s.isEmpty, s.count <= maxLength, !found.contains(s) else { continue }
                found.append(s)
                if found.count == max { return found }
            }
        }
        return found
    }
}

/// What shift and the open letter (⇧O) opens from a banner: its http(s) links, title, subtitle and body read as one text,
/// in text order, at most `BannerCode.max`, no repeats. A link ends at a space, a quote, `<`, `>` or `|` (Slack's
/// `<url|label>`). `. , ; : ! ?` and a closing bracket without its opening one at the end belong to the sentence.
public enum BannerLink {
    static let pattern = try! NSRegularExpression(pattern: "https?://[^\\s<>|\"'`“”‘’„]+", options: .caseInsensitive)
    private static let pairs: [Character: Character] = [")": "(", "]": "[", "}": "{"]

    public static func links(_ n: GzymsNotification) -> [URL] {
        links(in: [n.title, n.subtitle, n.body].compactMap { $0 }.joined(separator: "\n"))
    }

    public static func links(in text: String) -> [URL] {
        var found: [URL] = []
        for m in pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let r = Range(m.range, in: text) else { continue }
            var s = text[r]
            while let last = s.last,
                  ".,;:!?".contains(last) || pairs[last].map({ open in s.filter { $0 == last }.count > s.filter { $0 == open }.count }) == true {
                s.removeLast()
            }
            guard let url = URL(string: String(s), encodingInvalidCharacters: true), url.host()?.isEmpty == false, !found.contains(url) else { continue }
            found.append(url)
            if found.count == BannerCode.max { break }
        }
        return found
    }
}
