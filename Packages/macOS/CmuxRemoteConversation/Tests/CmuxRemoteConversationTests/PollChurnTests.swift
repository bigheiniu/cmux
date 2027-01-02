import Foundation
import Observation
import Testing
@testable import CmuxRemoteConversation

/// A poll that brings nothing new must not invalidate the view: each pane
/// polls every two seconds, and a spurious change re-renders its transcript.
@MainActor
@Suite struct PollChurnTests {
    private func page(_ json: String) throws -> ConversationPage {
        try JSONDecoder().decode(ConversationPage.self, from: Data(json.utf8))
    }

    private let sample = """
    {"state":"working","cursor":3,"turns":[
      {"id":"u1","role":"user","text":"hi","ts":1},
      {"id":"a1","role":"assistant","text":"hello\\n\\n[next]\\n1. a\\n2. b\\n[/next]","ts":2}
    ]}
    """

    private func observeEverything(_ m: RemoteConversationModel) {
        _ = m.status; _ = m.state; _ = m.pending; _ = m.hasPending; _ = m.turns
        _ = m.nextOptions; _ = m.nextTurnID; _ = m.canLoadEarlier; _ = m.loadingEarlier
        _ = m.sendState; _ = m.tailRevision; _ = m.echoes; _ = m.selected
    }

    @Test func unchangedPollChangesNothingObserved() throws {
        let m = RemoteConversationModel(target: .init(
            baseURL: URL(string: "http://127.0.0.1:1")!, origin: "https://x.example", sessionName: "s"))
        let p = try page(sample)
        m.applyPolled(p)
        let changed = Flag()
        withObservationTracking { observeEverything(m) } onChange: { changed.set() }
        m.applyPolled(p)
        #expect(!changed.value)
    }

    @Test func newTurnStillNotifies() throws {
        let m = RemoteConversationModel(target: .init(
            baseURL: URL(string: "http://127.0.0.1:1")!, origin: "https://x.example", sessionName: "s"))
        m.applyPolled(try page(sample))
        let changed = Flag()
        withObservationTracking { _ = m.turns } onChange: { changed.set() }
        m.applyPolled(try page(#"{"state":"idle","turns":[{"id":"u2","role":"user","text":"more","ts":5}]}"#))
        #expect(changed.value)
    }
}

private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var raised = false
    func set() { lock.lock(); raised = true; lock.unlock() }
    var value: Bool { lock.lock(); defer { lock.unlock() }; return raised }
}
