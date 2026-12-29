import Foundation

/// Links in a remote transcript are untrusted: only web links open.
enum LinkPolicy {
    static func allows(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return false }
        return !(url.host ?? "").isEmpty
    }
}

/// Inline markdown (bold, italic, code, links) as an AttributedString, with
/// bare web URLs in prose turned into links.
enum InlineMarkdown {
    private static let bareURL = Pattern.make(#"https?://[^\s<>"'`()\[\]\x{3000}-\x{303f}\x{4e00}-\x{9fff}\x{ff00}-\x{ffef}]+"#)
    private static let trailingPunctuation = CharacterSet(charactersIn: ".,;:!?")

    static func attributed(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(
            allowsExtendedAttributes: false,
            interpretedSyntax: .inlineOnlyPreservingWhitespace,
            failurePolicy: .returnPartiallyParsedIfPossible
        )
        var s = (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
        var found: [(Range<AttributedString.Index>, URL)] = []
        for run in s.runs where run.link == nil && !(run.inlinePresentationIntent?.contains(.code) ?? false) {
            let piece = String(s[run.range].characters)
            for m in bareURL.matches(in: piece, range: NSRange(piece.startIndex..., in: piece)) {
                guard let r = Range(m.range, in: piece) else { continue }
                var raw = String(piece[r])
                while let last = raw.unicodeScalars.last, trailingPunctuation.contains(last) { raw.removeLast() }
                guard let url = URL(string: raw), LinkPolicy.allows(url) else { continue }
                let lower = s.characters.index(run.range.lowerBound, offsetBy: piece.distance(from: piece.startIndex, to: r.lowerBound))
                let upper = s.characters.index(lower, offsetBy: raw.count)
                found.append((lower..<upper, url))
            }
        }
        for (range, url) in found { s[range].link = url }
        return s
    }
}

/// Option+Up / Option+Down through the owner's own messages.
enum MineNavigator {
    /// The message before `current`; from the bottom (nil or unknown) the newest.
    static func previous(in ids: [String], from current: String?) -> String? {
        guard !ids.isEmpty else { return nil }
        guard let current, let i = ids.firstIndex(of: current) else { return ids.last }
        return ids[max(0, i - 1)]
    }

    /// The message after `current`; nil means the bottom of the conversation.
    static func next(in ids: [String], from current: String?) -> String? {
        guard let current, let i = ids.firstIndex(of: current), i + 1 < ids.count else { return nil }
        return ids[i + 1]
    }
}
