@testable import CmuxRemoteConversation
import Testing

/// Ported from bmux-mobile tests/js/test_core.js so the desktop reads [next]
/// blocks exactly like the phone does.
@Suite struct NextStepsTests {
    @Test func takesTheTrailingBlockOnly() {
        let r = NextSteps.parse("Done.\n\n[next]\n- push it\n2. stop here\n[/next]\n")
        #expect(r.text == "Done.")
        #expect(r.options == ["push it", "stop here"])
        #expect(NextSteps.parse("one\n\n[next]\n- a\n[/next]\nmore") == NextSteps.Result(text: "one\n\nmore", options: []))
        #expect(NextSteps.parse("one\n[next]\n- a\ntwo\n\n[next]\n- b\n[/next]") == NextSteps.Result(text: "one\ntwo", options: ["b"]))
        let code = "```\n[next]\n- a\n```"
        #expect(NextSteps.parse(code) == NextSteps.Result(text: code, options: []))
    }

    @Test func takesAListWhoseClosingTagWasLeftOff() {
        #expect(NextSteps.parse("Done.\n\n[next]\n- go\n- stop") == NextSteps.Result(text: "Done.", options: ["go", "stop"]))
        let q = "see\n[next]\nis the tag name"
        #expect(NextSteps.parse(q) == NextSteps.Result(text: q, options: []))
    }

    @Test func keepsAtMostFourOptions() {
        let r = NextSteps.parse("x\n[next]\n- a\n- b\n- c\n- d\n- e\n[/next]")
        #expect(r.options == ["a", "b", "c", "d"])
    }

    @Test func textWithoutABlockIsUntouched() {
        #expect(NextSteps.parse("hello\n\n\n\nworld  ") == NextSteps.Result(text: "hello\n\n\n\nworld  ", options: []))
    }

    @Test func sendTextMatchesThePhone() {
        #expect(NextSteps.sendText(["push it"]) == "push it")
        #expect(NextSteps.sendText(["a", "b"]) == "1. a\n2. b")
        #expect(NextSteps.sendText([]) == nil)
    }
}
