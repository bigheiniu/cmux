import Foundation

/// Where Conversation mode reads from: a bmux-mobile server reachable on
/// loopback (the cockpit forwards it), and the tmux session to show.
public struct RemoteConversationTarget: Sendable, Equatable {
    /// e.g. `http://127.0.0.1:8790`. The server checks the Host header, so the
    /// forwarded port must equal the server's own.
    public let baseURL: URL
    /// Sent as `Origin` on every POST; must equal the server's `--origin`.
    public let origin: String
    public let sessionName: String

    public init(baseURL: URL, origin: String, sessionName: String) {
        self.baseURL = baseURL
        self.origin = origin
        self.sessionName = sessionName
    }
}

/// One conversation turn (API.md §3). Unknown fields are ignored and missing
/// ones defaulted, so a newer server does not blank the view.
struct Turn: Equatable, Sendable, Decodable, Identifiable {
    enum Role: Equatable, Sendable {
        case user, assistant, tools, system, other
    }

    var id: String
    var role: Role
    var text: String
    var ts: Double?
    var dim: Bool
    var via: String?
    /// The server's parse of the reply's [next] blocks (bmux-mobile `turn.next`), when it sent one.
    var next: NextSteps.Result?

    /// The [next] parse to show: the server's, else our own (an older server).
    var nextBlock: NextSteps.Result { next ?? NextSteps.parse(text) }

    init(id: String, role: Role, text: String, ts: Double?, dim: Bool, via: String?) {
        self.id = id
        self.role = role
        self.text = text
        self.ts = ts
        self.dim = dim
        self.via = via
    }

    private enum CodingKeys: String, CodingKey { case id, role, text, ts, dim, via, next }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(String.self, forKey: .id)) ?? UUID().uuidString
        switch (try? c.decodeIfPresent(String.self, forKey: .role)) ?? "" {
        case "user": role = .user
        case "assistant": role = .assistant
        case "tools": role = .tools
        case "system": role = .system
        default: role = .other
        }
        text = (try? c.decodeIfPresent(String.self, forKey: .text)) ?? ""
        ts = try? c.decodeIfPresent(Double.self, forKey: .ts)
        dim = (try? c.decodeIfPresent(Bool.self, forKey: .dim)) ?? false
        via = try? c.decodeIfPresent(String.self, forKey: .via)
        next = (try? c.decodeIfPresent(NextSteps.Result.self, forKey: .next)) ?? nil
    }
}

/// The parts of a pending prompt card the desktop shows; answering happens in
/// the terminal.
struct PendingSummary: Equatable, Sendable, Decodable {
    var kind: String?
    var title: String?
    var tool: String?
    var command: String?
    var description: String?
}

struct ConversationPage: Equatable, Sendable, Decodable {
    var state: String
    var turns: [Turn]
    var pending: PendingSummary?
    var hasPending: Bool
    var cursor: Int?

    private enum CodingKeys: String, CodingKey { case state, turns, pending, cursor }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        state = (try? c.decodeIfPresent(String.self, forKey: .state)) ?? "idle"
        turns = try c.decodeIfPresent([Turn].self, forKey: .turns) ?? []
        // A pending card in a shape we cannot read still counts as pending.
        hasPending = c.contains(.pending) && !((try? c.decodeNil(forKey: .pending)) ?? true)
        pending = try? c.decodeIfPresent(PendingSummary.self, forKey: .pending)
        cursor = try? c.decodeIfPresent(Int.self, forKey: .cursor)
    }
}

struct SessionSummary: Equatable, Sendable, Decodable {
    var key: String
    var name: String
    var state: String?
}

struct SessionsResponse: Equatable, Sendable, Decodable {
    var sessions: [SessionSummary]
    var warming: Bool

    private enum CodingKeys: String, CodingKey { case sessions, warming }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sessions = (try? c.decodeIfPresent([SessionSummary].self, forKey: .sessions)) ?? []
        warming = (try? c.decodeIfPresent(Bool.self, forKey: .warming)) ?? false
    }
}

private struct ErrorBody: Decodable {
    var ok: Bool?
    var reason: String?
    var queued: Bool?
    var duplicate: Bool?
    var maybe: Bool?
}

/// What happened to a send (API.md §4).
enum SendOutcome: Equatable, Sendable {
    case sent(queued: Bool, duplicate: Bool)
    /// The text may be sitting unsubmitted in Claude's input; never resend.
    case maybe
    case failed(reason: String, retryable: Bool)
    /// A redirect or non-JSON answer did not come from bmux-mobile.
    case signInExpired

    static func from(status: Int, contentType: String?, body: Data) -> SendOutcome {
        guard ResponseCheck.isServerJSON(status: status, contentType: contentType) else { return .signInExpired }
        let parsed = try? JSONDecoder().decode(ErrorBody.self, from: body)
        let reason = parsed?.reason ?? "HTTP \(status)"
        switch status {
        case 200 where parsed?.ok == true:
            return .sent(queued: parsed?.queued ?? false, duplicate: parsed?.duplicate ?? false)
        case 202: return .maybe
        case 502, 503: return .failed(reason: reason, retryable: true)
        default: return .failed(reason: reason, retryable: false)
        }
    }

    /// A timeout may have delivered the text; a refused connection did not.
    static func from(transportError: URLError) -> SendOutcome {
        switch transportError.code {
        case .timedOut, .networkConnectionLost: return .maybe
        default: return .failed(reason: "cannot connect", retryable: true)
        }
    }
}

enum ResponseCheck {
    static func isServerJSON(status: Int, contentType: String?) -> Bool {
        guard !(300..<400).contains(status) else { return false }
        return (contentType ?? "").lowercased().contains("application/json")
    }

    static func reason(_ body: Data) -> String? {
        (try? JSONDecoder().decode(ErrorBody.self, from: body))?.reason
    }
}
