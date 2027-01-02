import Foundation
import Observation

/// Owns one session's polling, paging and sending. Main-actor state; network
/// work runs in the client.
@MainActor @Observable
final class RemoteConversationModel {
    enum Status: Equatable {
        case loading, live, warming, signInExpired
        case unreachable(String)
        case notFound
    }

    enum SendState: Equatable {
        case idle, sending
        case done(SendOutcome)
    }

    private(set) var target: RemoteConversationTarget
    private(set) var status: Status = .loading
    private(set) var state: String = "idle"
    private(set) var pending: PendingSummary?
    private(set) var hasPending = false
    private(set) var turns: [DisplayTurn] = []
    private(set) var nextOptions: [String] = []
    private(set) var nextTurnID: String?
    private(set) var canLoadEarlier = false
    private(set) var loadingEarlier = false
    private(set) var sendState: SendState = .idle
    /// Bumped whenever the newest turn changes, so the view can follow the bottom.
    private(set) var tailRevision = 0
    /// Messages sent but not yet in the transcript.
    private(set) var echoes: [PendingEcho.Item] = []
    /// When the last poll succeeded (seconds since 1970), for the offline banner.
    private(set) var lastUpdate: TimeInterval?
    var selected: Set<Int> = []

    @ObservationIgnored private var client: RemoteConversationClient
    @ObservationIgnored private var key: String?
    @ObservationIgnored private var recent: [Turn] = []
    @ObservationIgnored private var older: [Turn] = []
    @ObservationIgnored private var recentCursor: Int?
    @ObservationIgnored private var olderCursor: Int?
    @ObservationIgnored private var cache: [String: (text: String, turn: DisplayTurn)] = [:]
    @ObservationIgnored private var lastSentText: String?

    init(target: RemoteConversationTarget) {
        self.target = target
        client = RemoteConversationClient(target: target)
    }

    var mineIDs: [String] { turns.filter { $0.kind == .mine && !$0.dim }.map(\.id) }

    func reset(_ target: RemoteConversationTarget) {
        guard target != self.target else { return }
        client.invalidate()
        self.target = target
        client = RemoteConversationClient(target: target)
        key = nil
        recent = []
        older = []
        recentCursor = nil
        olderCursor = nil
        cache = [:]
        turns = []
        nextOptions = []
        nextTurnID = nil
        selected = []
        sendState = .idle
        status = .loading
        echoes = []
        lastUpdate = nil
    }

    /// Polls every two seconds until the task is cancelled.
    func run() async {
        while !Task.isCancelled {
            await refresh()
            try? await Task.sleep(nanoseconds: 2_000_000_000)
        }
    }

    func refresh() async {
        do {
            let key = try await currentKey()
            let page = try await client.conversation(key: key)
            applyPolled(page)
        } catch {
            handle(error)
        }
    }

    func loadEarlier() async {
        guard let key, let cursor = olderCursor ?? recentCursor, !loadingEarlier else { return }
        loadingEarlier = true
        defer { loadingEarlier = false }
        do {
            let page = try await client.conversation(key: key, before: cursor)
            older = page.turns + older
            olderCursor = page.cursor
            if page.cursor == nil { canLoadEarlier = false }
            rebuild()
        } catch {
            handle(error)
        }
    }

    func toggle(_ index: Int) {
        if selected.contains(index) { selected.remove(index) } else { selected.insert(index) }
    }

    func sendSelected() async {
        let picked = selected.sorted().compactMap { nextOptions.indices.contains($0) ? nextOptions[$0] : nil }
        guard let text = NextSteps.sendText(picked) else { return }
        await send(text)
    }

    /// The message box: returns whether the draft should be kept.
    func sendMessage(_ text: String) async -> Bool {
        await send(text)
        guard case .done(let outcome) = sendState else { return true }
        return ComposerPolicy.keepsDraft(after: outcome)
    }

    /// Retry only after a failure that sent nothing; a fresh client_id each time.
    func retry() async {
        guard case .done(.failed(_, true)) = sendState, let text = lastSentText else { return }
        await send(text)
    }

    private func send(_ text: String) async {
        guard sendState != .sending, let key else { return }
        lastSentText = text
        sendState = .sending
        let outcome = await client.send(key: key, text: text)
        sendState = .done(outcome)
        let now = Date().timeIntervalSince1970
        switch outcome {
        case .sent(let queued, _):
            selected = []
            echoes.append(.init(text: text, at: now, queued: queued))
        case .maybe:
            selected = []
        case .failed, .signInExpired:
            break
        }
        await refresh()
    }

    /// Stop button: Escape interrupts Claude.
    func stop() async {
        guard let key else { return }
        _ = await client.sendKey(key: key, name: "Escape")
        await refresh()
    }

    private func currentKey() async throws -> String {
        if let key { return key }
        let resolved = try await client.resolveKey()
        key = resolved
        return resolved
    }

    private func handle(_ error: any Error) {
        switch error as? RemoteConversationClient.Failure {
        case .warming?: status = .warming
        case .notFound?:
            // A renamed or restarted session gets a new key: look it up again next time.
            if key != nil { key = nil } else { status = .notFound }
        case .signInExpired?: status = .signInExpired
        case .unreachable(let detail)?: status = .unreachable(detail)
        case .http(let code, let reason)?: status = .unreachable(reason.isEmpty ? "HTTP \(code)" : reason)
        case .undecodable?: status = .unreachable("unexpected answer")
        case nil: status = .unreachable(error.localizedDescription)
        }
    }

    /// One successful poll.
    func applyPolled(_ page: ConversationPage) {
        apply(page)
        status = .live
        lastUpdate = Date().timeIntervalSince1970
    }

    private func apply(_ page: ConversationPage) {
        state = page.state
        pending = page.pending
        hasPending = page.hasPending
        recent = page.turns
        recentCursor = page.cursor
        if older.isEmpty { canLoadEarlier = page.cursor != nil }
        rebuild()
        let reconciled = PendingEcho.reconcile(echoes, turns: older + recent, now: Date().timeIntervalSince1970)
        if reconciled != echoes { echoes = reconciled }
        let options = NextCardRule.options(turns: older + recent, state: page.state, hasPending: page.hasPending)
        let talkID = NextCardRule.newestTalk(older + recent)?.id
        if talkID != nextTurnID || options != nextOptions {
            selected = []
            if talkID != nextTurnID, sendState != .sending { sendState = .idle }
        }
        nextOptions = options
        nextTurnID = options.isEmpty ? nil : talkID
    }

    private func rebuild() {
        let recentIDs = Set(recent.map(\.id))
        let all = older.filter { !recentIDs.contains($0.id) } + recent
        var seen = Set<String>()
        var built: [DisplayTurn] = []
        var nextCache: [String: (text: String, turn: DisplayTurn)] = [:]
        for t in all where seen.insert(t.id).inserted {
            let d: DisplayTurn
            if let hit = cache[t.id], hit.text == t.text, hit.turn.dim == t.dim { d = hit.turn } else { d = DisplayTurn(t) }
            nextCache[t.id] = (t.text, d)
            built.append(d)
        }
        cache = nextCache
        let oldTail = turns.last
        if built != turns { turns = built }
        if turns.last != oldTail { tailRevision &+= 1 }
    }
}
