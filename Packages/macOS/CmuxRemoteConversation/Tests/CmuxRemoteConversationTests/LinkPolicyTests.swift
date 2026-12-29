@testable import CmuxRemoteConversation
import Foundation
import Testing

@Suite struct LinkPolicyTests {
    @Test func opensOnlyWebLinks() {
        #expect(LinkPolicy.allows(URL(string: "https://example.com/a")!))
        #expect(LinkPolicy.allows(URL(string: "HTTP://example.com")!))
        #expect(!LinkPolicy.allows(URL(string: "file:///etc/passwd")!))
        #expect(!LinkPolicy.allows(URL(string: "javascript:alert(1)")!))
        #expect(!LinkPolicy.allows(URL(string: "cmux://open")!))
        #expect(!LinkPolicy.allows(URL(string: "https://")!))
    }

    @Test func bareURLsInProseBecomeLinks() {
        let s = InlineMarkdown.attributed("see https://example.com/x, and `https://code.example` too")
        let links = s.runs.compactMap { $0.link }
        #expect(links == [URL(string: "https://example.com/x")!])
    }
}
