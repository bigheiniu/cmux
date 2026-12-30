import Foundation
import Testing
@testable import CmuxRemoteConversation

/// bmux-mobile's shared examples: the server, the phone and this view must agree.
@Suite("Shared bmux-mobile spec")
struct SharedSpecTests {
    struct Case: Decodable, Sendable, CustomTestStringConvertible {
        let name: String
        let input: String
        let text: String
        let options: [String]
        var testDescription: String { name }
        private enum CodingKeys: String, CodingKey { case name, input = "in", text, options }
    }

    static let nextCases: [Case] = {
        struct File: Decodable { let cases: [Case] }
        guard let url = Bundle.module.url(forResource: "next_steps", withExtension: "json", subdirectory: "Fixtures"),
              let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(File.self, from: data) else { return [] }
        return file.cases
    }()

    @Test("The vendored spec loads")
    func loads() { #expect(!Self.nextCases.isEmpty) }

    @Test("NextSteps.parse matches the spec", arguments: nextCases)
    func nextSteps(_ c: Case) {
        #expect(NextSteps.parse(c.input) == .init(text: c.text, options: c.options))
    }

    @Test("A turn uses the server's parse when it sends one")
    func serverNext() throws {
        let json = #"{"id":"a","role":"assistant","text":"x\n[next]\n- a\n[/next]","next":{"text":"srv","options":["b"]}}"#
        let turn = try JSONDecoder().decode(Turn.self, from: Data(json.utf8))
        #expect(turn.nextBlock == .init(text: "srv", options: ["b"]))
        let old = try JSONDecoder().decode(Turn.self, from: Data(#"{"id":"a","role":"assistant","text":"x\n[next]\n- a\n[/next]"}"#.utf8))
        #expect(old.nextBlock == .init(text: "x", options: ["a"]))
    }
}
