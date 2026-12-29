@testable import CmuxRemoteConversation
import Testing

/// Ported from bmux-mobile tests/js/test_core.js (blocks, tableRows).
@Suite struct MarkdownBlocksTests {
    @Test func fenceTableListHeading() {
        let b = MarkdownBlocks.parse("Hi `x`\n\n```sql\nA\nB\n```\n| a | b |\n|---|---|\n| 1 | 2 |\n| 3 | 4 |\n- one\n- two\n\n## H")
        #expect(b.count == 5)
        #expect(b[0] == .paragraph("Hi `x`"))
        #expect(b[1] == .code(lang: "sql", text: "A\nB"))
        #expect(b[2] == .table(text: "| a | b |\n|---|---|\n| 1 | 2 |\n| 3 | 4 |"))
        #expect(b[3] == .list(ordered: false, items: [.init(text: "one", level: 0), .init(text: "two", level: 0)]))
        #expect(b[4] == .heading("H"))
    }

    @Test func aListRightAfterALineStartsAList() {
        let b = MarkdownBlocks.parse("**How it was counted**\n- uses the plan definition:\n  - GLM runs 8 times\n  - A9 passes twice\n- 48 tasks in range\nSo 48 - 4 = 44.")
        #expect(b.count == 3)
        #expect(b[0] == .paragraph("**How it was counted**"))
        #expect(b[1] == .list(ordered: false, items: [
            .init(text: "uses the plan definition:", level: 0),
            .init(text: "GLM runs 8 times", level: 1),
            .init(text: "A9 passes twice", level: 1),
            .init(text: "48 tasks in range", level: 0),
        ]))
        #expect(b[2] == .paragraph("So 48 - 4 = 44."))
    }

    @Test func anOrderedListInterruptsAParagraphOnlyFromOne() {
        #expect(MarkdownBlocks.parse("Steps:\n1. a\n2. b").count == 2)
        #expect(MarkdownBlocks.parse("It was\n2024. A year") == [.paragraph("It was\n2024. A year")])
    }

    @Test func aHeadingAfterTextStartsAHeading() {
        #expect(MarkdownBlocks.parse("intro\n## Next\nbody") == [.paragraph("intro"), .heading("Next"), .paragraph("body")])
    }

    @Test func tableRowsDropTheRuleAndUnescapePipes() {
        #expect(MarkdownBlocks.tableRows("| a | b |\n|---|:-:|\n| 1 | x \\| y |") == [["a", "b"], ["1", "x | y"]])
    }
}
