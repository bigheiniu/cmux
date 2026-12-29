import Foundation

/// A turn ready to draw: blocks parsed and inline markdown built once, so rows
/// under the LazyVStack only read immutable values.
struct DisplayTurn: Equatable, Identifiable, Sendable {
    enum Kind: Equatable, Sendable { case mine, agent, note }

    enum Block: Equatable, Sendable {
        case paragraph(AttributedString)
        case heading(AttributedString)
        case list(ordered: Bool, items: [ListItem])
        case code(lang: String, text: String)
        case table(header: [AttributedString], rows: [[AttributedString]])
    }

    struct ListItem: Equatable, Sendable {
        var text: AttributedString
        var level: Int
    }

    var id: String
    var kind: Kind
    var dim: Bool
    var plain: String
    var blocks: [Block]

    /// One line for the My messages menu.
    var title: String {
        let first = plain.split(separator: "\n", omittingEmptySubsequences: true).first.map(String.init) ?? plain
        return first.count > 80 ? String(first.prefix(79)) + "…" : first
    }

    init(_ turn: Turn) {
        id = turn.id
        dim = turn.dim
        switch turn.role {
        case .user:
            kind = .mine
            plain = turn.text
            blocks = []
        case .assistant:
            kind = .agent
            plain = NextSteps.parse(turn.text).text
            blocks = MarkdownBlocks.parse(plain).map(Self.block)
        case .tools, .system, .other:
            kind = .note
            plain = turn.text
            blocks = []
        }
    }

    private static func block(_ b: MarkdownBlock) -> Block {
        switch b {
        case .paragraph(let s): return .paragraph(InlineMarkdown.attributed(s))
        case .heading(let s): return .heading(InlineMarkdown.attributed(s))
        case .list(let ordered, let items):
            return .list(ordered: ordered, items: items.map { ListItem(text: InlineMarkdown.attributed($0.text), level: $0.level) })
        case .code(let lang, let text): return .code(lang: lang, text: text)
        case .table(let text):
            let rows = MarkdownBlocks.tableRows(text).map { $0.map(InlineMarkdown.attributed) }
            return .table(header: rows.first ?? [], rows: Array(rows.dropFirst()))
        }
    }
}
