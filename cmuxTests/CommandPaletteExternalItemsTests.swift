import Foundation
import Testing

#if canImport(cmux_DEV)
@testable import cmux_DEV
#elseif canImport(cmux)
@testable import cmux
#endif

/// The item store is process-wide, so the suite runs serially and every test
/// uses its own key and removes it afterwards.
@Suite("Command palette external items", .serialized)
struct CommandPaletteExternalItemsTests {
    private func uniqueKey(_ name: String) -> String {
        "test.\(name).\(UUID().uuidString.prefix(8))"
    }

    @Test("palette.set_items stores a labelled group that palette.clear_items removes")
    func setAndClear() throws {
        let key = uniqueKey("set")
        defer { CommandPaletteExternalItemStore.shared.remove(key) }
        let result = TerminalController.shared.v2PaletteSetItems(params: [
            "key": key,
            "label": "tmux · dev02",
            "items": [
                ["id": "s1", "title": "rsi-project", "subtitle": "RSI", "keywords": ["rsi"], "value": "put:rsi-project"],
                ["title": "sev2", "value": "put:sev2"],
            ],
        ])
        guard case .ok = result else {
            Issue.record("palette.set_items failed: \(result)")
            return
        }
        let group = try #require(CommandPaletteExternalItemStore.shared.snapshot().groups.first { $0.key == key })
        #expect(group.label == "tmux · dev02")
        #expect(group.items.map(\.title) == ["rsi-project", "sev2"])
        #expect(group.items.map(\.value) == ["put:rsi-project", "put:sev2"])
        #expect(group.items[1].id == "1")

        guard case .ok = TerminalController.shared.v2PaletteClearItems(params: ["key": key]) else {
            Issue.record("palette.clear_items failed")
            return
        }
        #expect(CommandPaletteExternalItemStore.shared.snapshot().groups.contains { $0.key == key } == false)
    }

    @Test("Malformed items and bad keys are rejected without touching the store", arguments: [
        ["key": "ok", "items": "nope"] as [String: Any],
        ["key": "ok", "items": [["title": "", "value": "v"]]],
        ["key": "ok", "items": [["title": "t"]]],
        ["key": "bad key", "items": [["title": "t", "value": "v"]]],
    ])
    func rejectsMalformed(_ params: [String: Any]) {
        let before = CommandPaletteExternalItemStore.shared.snapshot().revision
        guard case .err = TerminalController.shared.v2PaletteSetItems(params: params) else {
            Issue.record("accepted \(params)")
            return
        }
        #expect(CommandPaletteExternalItemStore.shared.snapshot().revision == before)
    }

    @Test("Display text drops control characters and is capped")
    func cleansText() throws {
        let group = try #require(CommandPaletteExternalItemStore.group(
            key: "k",
            label: nil,
            items: [["title": "a\u{1b}[31mb\n c", "value": "v"]]
        ))
        #expect(group.label == "k")
        #expect(group.items[0].title == "a [31mb c")
        let long = String(repeating: "x", count: 1000)
        #expect(CommandPaletteExternalItemStore.cleanText(long).count == CommandPaletteExternalItemStore.maxTextLength)
    }

    @Test("Rows carry the group label and choosing one hands back the key and value")
    func rowsRunWithKeyAndValue() {
        let group = CommandPaletteExternalItemStore.Group(key: "cockpit", label: "tmux", items: [
            .init(id: "a", title: "alpha", subtitle: "", keywords: ["x"], value: "put:alpha"),
            .init(id: "b", title: "beta", subtitle: "docs", keywords: [], value: "opendoc:u"),
        ])
        var ran: [String] = []
        let rows = CommandPaletteExternalItemCommands.commands(groups: [group], startRank: 7) { key, value in
            ran.append(key + "|" + value)
        }
        #expect(rows.map(\.title) == ["alpha", "beta"])
        #expect(rows.map(\.rank) == [7, 8])
        #expect(rows.allSatisfy { $0.kindLabel == "tmux" && $0.dismissOnRun })
        #expect(rows[1].subtitle == "tmux • docs")
        #expect(Set(rows.map(\.id)).count == 2)
        rows[1].action()
        #expect(ran == ["cockpit|opendoc:u"])
    }

    @Test("Rows join switcher searches only once something is typed")
    func onlyWithAQuery() {
        #expect(ContentView.commandPaletteSwitcherIncludesExternalItems(query: "rsi"))
        #expect(!ContentView.commandPaletteSwitcherIncludesExternalItems(query: ""))
        #expect(!ContentView.commandPaletteSwitcherIncludesExternalItems(query: "   "))
        #expect(!ContentView.commandPaletteSwitcherIncludesExternalItems(query: ">rsi"))
    }

    @Test("An unchanged push does not bump the revision")
    func unchangedPushKeepsRevision() throws {
        let key = uniqueKey("same")
        defer { CommandPaletteExternalItemStore.shared.remove(key) }
        let group = try #require(CommandPaletteExternalItemStore.group(key: key, label: "L", items: [["title": "t", "value": "v"]]))
        CommandPaletteExternalItemStore.shared.set(group)
        let revision = CommandPaletteExternalItemStore.shared.snapshot().revision
        CommandPaletteExternalItemStore.shared.set(group)
        #expect(CommandPaletteExternalItemStore.shared.snapshot().revision == revision)
    }
}
