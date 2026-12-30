import Foundation

/// A port of bmux-mobile `core.js` `nextSteps`: a reply's `[next]` blocks
/// (next_steps.py asks Claude for one) become option buttons.
///
/// A turn can hold several messages, so blocks in the middle are removed too;
/// only one at the very end gives options. The closing tag is sometimes left
/// off. Code fences are left alone. At most four options.
public enum NextSteps {
    public struct Result: Equatable, Sendable, Decodable {
        public var text: String
        public var options: [String]
    }

    private static let item = Pattern.make(#"^\s*(?:[-*]|\d+[.)])\s+"#)
    private static let fenceLine = Pattern.make(#"^\s*(```|~~~)"#)
    private static let openTag = Pattern.make(#"^\[next\][ \t]*$"#)
    private static let closeTag = Pattern.make(#"^\[/next\]\s*$"#)
    private static let anyTag = Pattern.make(#"^\[(/)?next\][ \t]*$"#)
    private static let blankRun = Pattern.make(#"\n{3,}"#)

    public static func parse(_ text: String) -> Result {
        let lines = text.components(separatedBy: "\n")
        var out: [String] = []
        var options: [String] = []
        var fence = false
        var found = false
        var i = 0
        while i < lines.count {
            let line = lines[i]
            if Pattern.test(fenceLine, line) { fence.toggle() }
            if !fence, Pattern.test(openTag, line) {
                // Between the two tags every line is an option, list marker or not;
                // without a closing tag only list lines are.
                var end = i + 1
                while end < lines.count, end - i <= 12, !Pattern.test(anyTag, lines[end]) { end += 1 }
                let closed = end < lines.count && Pattern.test(closeTag, lines[end])
                var j = i + 1
                var picked: [String] = []
                while j < lines.count, closed ? j < end : (Pattern.test(item, lines[j]) || lines[j].isBlank) {
                    if !lines[j].isBlank { picked.append(Pattern.replace(item, in: lines[j], with: "").trimmed) }
                    j += 1
                }
                if !picked.isEmpty {
                    if j < lines.count, Pattern.test(closeTag, lines[j]) { j += 1 }
                    found = true
                    let rest = lines[j...].joined()
                    options = rest.isBlank ? Array(picked.prefix(4)) : []
                    i = j
                    continue
                }
            }
            if !line.isBlank { options = [] }
            out.append(line)
            i += 1
        }
        guard found else { return Result(text: text, options: []) }
        let joined = Pattern.replace(blankRun, in: out.joined(separator: "\n"), with: "\n\n")
        return Result(text: joined.trimmedEnd, options: options)
    }

    /// What the phone sends for the picked options: one as is, several numbered.
    public static func sendText(_ picked: [String]) -> String? {
        switch picked.count {
        case 0: return nil
        case 1: return picked[0]
        default: return picked.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
        }
    }
}

/// When the phone shows the Next card: the newest talk turn (user or
/// assistant) is the assistant's, Claude is not working, and no prompt card is
/// pending.
enum NextCardRule {
    static func newestTalk(_ turns: [Turn]) -> Turn? {
        turns.last { $0.role == .user || $0.role == .assistant }
    }

    static func options(turns: [Turn], state: String, hasPending: Bool) -> [String] {
        guard state != "working", !hasPending,
              let talk = newestTalk(turns), talk.role == .assistant else { return [] }
        return talk.nextBlock.options
    }
}
