@testable import CmuxRemoteConversation
import Foundation
import Testing

/// Fixtures shaped like API.md §2 and §3.
@Suite struct ConversationDecodingTests {
    static let page = #"""
    {"ok":true,"key":"$12@1765500000","kind":"claude","state":"waiting","cursor":12,"total":42,
     "turns":[
      {"id":"u1","role":"user","text":"fix it","html_safe":false,"ts":1765599000.0,"dim":false,"via":"type","blocks":[],"code_blocks":[],"tools":null,"speak":null},
      {"id":"t1","role":"tools","text":"Read 9 files · Edited 4 files","ts":1765599001.0,"dim":false,"via":null,
       "tools":{"read":9,"changed":4,"commands":0,"other":1,"added":186,"removed":142,"names":[{"name":"Read","summary":"retry.py"}]}},
      {"id":"a1","role":"assistant","text":"Done.\n\n[next]\n- push\n[/next]","ts":1765599002.0,"dim":false,"via":null,
       "blocks":[{"t":"p","text":"Done."}],"speak":{"id":"s","text":"Done.","full":"Done.","chars":5,"secs":1}},
      {"id":"x1","role":"system","text":"Interrupted","dim":true}
     ],
     "pending":{"kind":"permission","sig":"a1b2","tool":"Bash","command":"pnpm test","file_path":null,
       "description":"Run tests","title":"Do you want to proceed?",
       "choices":[{"n":1,"label":"Yes","note":"Just this once","current":true,"esc":false}],"destructive":null,"speak":null}}
    """#

    @Test func decodesAPage() throws {
        let p = try JSONDecoder().decode(ConversationPage.self, from: Data(Self.page.utf8))
        #expect(p.state == "waiting")
        #expect(p.cursor == 12)
        #expect(p.turns.map(\.role) == [.user, .tools, .assistant, .system])
        #expect(p.turns[0].via == "type")
        #expect(p.turns[3].dim)
        #expect(p.pending?.kind == "permission")
        #expect(p.pending?.command == "pnpm test")
    }

    @Test func nullPendingAndUnknownRolesAreTolerated() throws {
        let json = #"{"ok":true,"state":"idle","turns":[{"id":"q","role":"narrator"}],"pending":null,"cursor":null,"total":1}"#
        let p = try JSONDecoder().decode(ConversationPage.self, from: Data(json.utf8))
        #expect(p.pending == nil)
        #expect(p.cursor == nil)
        #expect(p.turns[0].role == .other)
        #expect(p.turns[0].text == "")
    }

    @Test func decodesSessions() throws {
        let json = #"{"t":"snap","now":1,"sessions":[{"key":"$1@17","name":"rufus-sft","folder":"x","kind":"claude","state":"idle"}]}"#
        let s = try JSONDecoder().decode(SessionsResponse.self, from: Data(json.utf8))
        #expect(s.sessions.first(where: { $0.name == "rufus-sft" })?.key == "$1@17")
        #expect(s.warming == false)
    }

    @Test func keysArePercentEncodedInPaths() {
        let target = RemoteConversationTarget(baseURL: URL(string: "http://127.0.0.1:8790")!, origin: "https://o", sessionName: "n")
        let url = RemoteConversationClient.url(target, path: ["api", "s", "$1@17", "conversation"], query: [("limit", "60")])
        #expect(url.absoluteString == "http://127.0.0.1:8790/api/s/%241%4017/conversation?limit=60")
    }

    @Test func nextCardShowsOnlyAfterAnIdleAssistantReply() throws {
        let p = try JSONDecoder().decode(ConversationPage.self, from: Data(Self.page.utf8))
        // Waiting with a pending card: no options.
        #expect(NextCardRule.options(turns: p.turns, state: "waiting", hasPending: true) == [])
        #expect(NextCardRule.options(turns: p.turns, state: "idle", hasPending: false) == ["push"])
        #expect(NextCardRule.options(turns: p.turns, state: "working", hasPending: false) == [])
        let mine = Turn(id: "u2", role: .user, text: "go", ts: nil, dim: false, via: nil)
        #expect(NextCardRule.options(turns: p.turns + [mine], state: "idle", hasPending: false) == [])
    }
}
