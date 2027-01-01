import Testing
@testable import CmuxRemoteConversation

@Suite("Composer")
struct ComposerPolicyTests {
    @Test("Plain text is sent trimmed")
    func plain() {
        #expect(ComposerPolicy.check("  hello\nworld \n", pending: false) == .send("hello\nworld"))
    }

    @Test("Empty drafts send nothing")
    func empty() {
        #expect(ComposerPolicy.check(" \n\t", pending: false) == .empty)
    }

    @Test("Slash commands go to the terminal")
    func slash() {
        #expect(ComposerPolicy.check("/compact", pending: false) == .needsTerminal(.slashCommand))
        #expect(ComposerPolicy.check("  /model", pending: false) == .needsTerminal(.slashCommand))
        #expect(ComposerPolicy.check("a/b path", pending: false) == .send("a/b path"))
    }

    @Test("A pending prompt is answered in the terminal")
    func pending() {
        #expect(ComposerPolicy.check("yes", pending: true) == .needsTerminal(.pendingPrompt))
    }

    @Test("Text over the server's 16 KB limit is refused")
    func tooLong() {
        let big = String(repeating: "x", count: ComposerPolicy.maxBytes + 1)
        #expect(ComposerPolicy.check(big, pending: false) == .tooLong)
        let fits = String(repeating: "x", count: ComposerPolicy.maxBytes)
        #expect(ComposerPolicy.check(fits, pending: false) == .send(fits))
    }

    @Test("The draft is kept only when nothing was sent")
    func keepDraft() {
        #expect(ComposerPolicy.keepsDraft(after: .failed(reason: "x", retryable: true)))
        #expect(!ComposerPolicy.keepsDraft(after: .maybe))
    }

    @Test("The same text again within a few seconds is a repeat, not a new message")
    func repeats() {
        let last = ComposerPolicy.Submitted(text: "hi", at: 100)
        #expect(ComposerPolicy.isRepeat("hi", last: last, now: 102))
        #expect(!ComposerPolicy.isRepeat("hi", last: last, now: 100 + ComposerPolicy.repeatWindow + 1))
        #expect(!ComposerPolicy.isRepeat("other", last: last, now: 101))
        #expect(!ComposerPolicy.isRepeat("hi", last: nil, now: 101))
    }
}
