@testable import CmuxRemoteConversation
import Foundation
import Testing

/// API.md §4 send outcomes.
@Suite struct SendOutcomeTests {
    private func map(_ status: Int, _ body: String, type: String = "application/json") -> SendOutcome {
        SendOutcome.from(status: status, contentType: type, body: Data(body.utf8))
    }

    @Test func okIsSent() {
        #expect(map(200, #"{"ok":true,"queued":true,"client_id":"x"}"#) == .sent(queued: true, duplicate: false))
        #expect(map(200, #"{"ok":true,"queued":false,"client_id":"x","duplicate":true}"#) == .sent(queued: false, duplicate: true))
    }

    @Test func partialIsMaybeAndNeverRetried() {
        #expect(map(202, #"{"ok":false,"maybe":true,"reason":"partial","client_id":"x"}"#) == .maybe)
    }

    @Test func tmuxFailureCanBeRetried() {
        #expect(map(502, #"{"ok":false,"reason":"tmux send failed"}"#) == .failed(reason: "tmux send failed", retryable: true))
        #expect(map(503, #"{"ok":false,"reason":"warming"}"#) == .failed(reason: "warming", retryable: true))
    }

    @Test func otherErrorsAreFinal() {
        #expect(map(400, #"{"ok":false,"reason":"empty"}"#) == .failed(reason: "empty", retryable: false))
        #expect(map(403, #"{"ok":false,"reason":"bad origin"}"#) == .failed(reason: "bad origin", retryable: false))
    }

    @Test func aRedirectOrHTMLIsNotTheServer() {
        #expect(map(302, "") == .signInExpired)
        #expect(map(200, "<html>", type: "text/html") == .signInExpired)
    }

    @Test func transportErrors() {
        #expect(SendOutcome.from(transportError: URLError(.timedOut)) == .maybe)
        #expect(SendOutcome.from(transportError: URLError(.networkConnectionLost)) == .maybe)
        #expect(SendOutcome.from(transportError: URLError(.cannotConnectToHost)) == .failed(reason: "cannot connect", retryable: true))
    }
}
