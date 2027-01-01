import Testing
@testable import CmuxRemoteConversation

@Suite("Composer feedback")
struct ComposerFeedbackTests {
    private func user(_ id: String, _ text: String, ts: Double) -> Turn {
        Turn(id: id, role: .user, text: text, ts: ts, dim: false, via: nil)
    }

    @Test("A sent message stays as a pending echo until the transcript shows it")
    func echoUntilTranscript() {
        let sent = [PendingEcho.Item(text: "run the eval", at: 100)]
        #expect(PendingEcho.reconcile(sent, turns: [user("u1", "older", ts: 50)], now: 101) == sent)
        #expect(PendingEcho.reconcile(sent, turns: [user("u2", "  run the eval\n", ts: 100.5)], now: 102).isEmpty)
    }

    @Test("An identical older message does not count as the echo")
    func olderTwinDoesNotMatch() {
        let sent = [PendingEcho.Item(text: "yes", at: 100)]
        #expect(PendingEcho.reconcile(sent, turns: [user("u1", "yes", ts: 40)], now: 101) == sent)
    }

    @Test("Echoes expire so a lost message does not linger forever")
    func expiry() {
        let sent = [PendingEcho.Item(text: "hi", at: 100)]
        #expect(PendingEcho.reconcile(sent, turns: [], now: 100 + PendingEcho.maxAge + 1).isEmpty)
    }

    @Test("Send turns into Stop only while Claude works and the box is empty")
    func stopButton() {
        #expect(ComposerPolicy.showsStop(state: "working", draft: "  "))
        #expect(!ComposerPolicy.showsStop(state: "working", draft: "more"))
        #expect(!ComposerPolicy.showsStop(state: "idle", draft: ""))
    }

    @Test("Offline shows once the last good update is stale")
    func offline() {
        #expect(!ConnectionBanner.isStale(lastUpdate: 100, now: 105))
        #expect(ConnectionBanner.isStale(lastUpdate: 100, now: 100 + ConnectionBanner.staleAfter + 1))
        #expect(!ConnectionBanner.isStale(lastUpdate: nil, now: 1000))
    }
}
