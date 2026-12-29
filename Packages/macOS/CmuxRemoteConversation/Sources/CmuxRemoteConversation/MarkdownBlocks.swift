import Foundation

/// A port of bmux-mobile `core.js` `blocks` and `tableRows`: agent markdown
/// split into paragraphs, headings, lists, fenced code and pipe tables.
public enum MarkdownBlock: Equatable, Sendable {
    public struct Item: Equatable, Sendable {
        public var text: String
        public var level: Int
    }

    case paragraph(String)
    case heading(String)
    case list(ordered: Bool, items: [Item])
    case code(lang: String, text: String)
    case table(text: String)
}

enum MarkdownBlocks {
    private static let fence = Pattern.make(#"^\s*(```|~~~)\s*([\w+.-]*)\s*$"#)
    private static let tableRow = Pattern.make(#"^\s*\|.*\|\s*$"#)
    private static let listItem = Pattern.make(#"^(\s*)([-*\x{2022}]|\d+[.)])\s+(.*)$"#)
    private static let heading = Pattern.make(#"^\s*#{1,6}\s+(.*)$"#)
    private static let digit = Pattern.make(#"\d"#)
    private static let startsAtOne = Pattern.make(#"^1\D"#)
    private static let continuation = Pattern.make(#"^\s{2,}\S"#)
    private static let rule = Pattern.make(#"^\s*\|[\s:|-]+\|\s*$"#)
    private static let leadingPipe = Pattern.make(#"^\|"#)
    private static let trailingPipe = Pattern.make(#"(?<!\\)\|$"#)
    private static let cellSplit = Pattern.make(#"(?<!\\)\|"#)

    static func parse(_ text: String) -> [MarkdownBlock] {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        var out: [MarkdownBlock] = []
        var para: [String] = []
        func flush() {
            if !para.isEmpty { out.append(.paragraph(para.joined(separator: "\n"))); para = [] }
        }
        var i = 0
        while i < lines.count {
            let ln = lines[i]
            if let f = Pattern.groups(fence, ln) {
                flush()
                var body: [String] = []
                var j = i + 1
                while j < lines.count, !Pattern.test(fence, lines[j]) { body.append(lines[j]); j += 1 }
                out.append(.code(lang: f[2], text: body.joined(separator: "\n")))
                i = j + 1
                continue
            }
            if Pattern.test(tableRow, ln) {
                flush()
                var rows: [String] = []
                var j = i
                while j < lines.count, Pattern.test(tableRow, lines[j]) { rows.append(lines[j]); j += 1 }
                out.append(.table(text: rows.joined(separator: "\n")))
                i = j
                continue
            }
            if ln.isBlank { flush(); i += 1; continue }
            if let h = Pattern.groups(heading, ln) { flush(); out.append(.heading(h[1])); i += 1; continue }
            // A bullet list may interrupt a paragraph ("**Title**\n- item"); an ordered one only
            // when it starts at 1, so "in\n2024. the year" stays text. Indented items nest (1, 2).
            if let li = Pattern.groups(listItem, ln),
               para.isEmpty || !Pattern.test(digit, li[2]) || Pattern.test(startsAtOne, li[2]) {
                flush()
                let ordered = Pattern.test(digit, li[2])
                let level = min(2, li[1].replacingOccurrences(of: "\t", with: "  ").count / 2)
                if case .list(let lastOrdered, var items)? = out.last,
                   i > 0, !lines[i - 1].isBlank,
                   lastOrdered == ordered || level > 0 || (items.last?.level ?? 0) > 0 {
                    items.append(.init(text: li[3], level: level))
                    out[out.count - 1] = .list(ordered: lastOrdered, items: items)
                } else {
                    out.append(.list(ordered: ordered, items: [.init(text: li[3], level: level)]))
                }
                i += 1
                continue
            }
            if para.isEmpty, Pattern.test(continuation, ln), case .list(let ordered, var items)? = out.last, !items.isEmpty {
                items[items.count - 1].text += " " + ln.trimmed
                out[out.count - 1] = .list(ordered: ordered, items: items)
                i += 1
                continue
            }
            para.append(ln)
            i += 1
        }
        flush()
        return out
    }

    /// A pipe table's cells, without the rule line; `\|` is a literal pipe.
    static func tableRows(_ text: String) -> [[String]] {
        text.components(separatedBy: "\n")
            .filter { !$0.isBlank && !Pattern.test(rule, $0) }
            .map { line in
                var s = Pattern.replace(leadingPipe, in: line.trimmed, with: "")
                s = Pattern.replace(trailingPipe, in: s, with: "")
                return split(s).map { $0.replacingOccurrences(of: "\\|", with: "|").trimmed }
            }
    }

    private static func split(_ s: String) -> [String] {
        var cells: [String] = []
        var start = s.startIndex
        for m in cellSplit.matches(in: s, range: NSRange(s.startIndex..., in: s)) {
            guard let r = Range(m.range, in: s) else { continue }
            cells.append(String(s[start..<r.lowerBound]))
            start = r.upperBound
        }
        cells.append(String(s[start...]))
        return cells
    }
}
