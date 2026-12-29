import Foundation

/// Parsed `surface.conversation.set` params.
///
/// `{surface_id, state: on|off|toggle, base_url?, origin?, session?}`. Turning
/// the conversation on needs a target: a loopback `base_url` (the app only
/// talks to a server forwarded to this Mac), the `origin` that server expects,
/// and the tmux `session` to render.
struct TerminalConversationRequest: Equatable {
    enum State: String, Equatable {
        case on, off, toggle
    }

    struct Target: Equatable {
        let baseURL: URL
        let origin: String
        let sessionName: String
    }

    enum ParseError: Error, Equatable {
        case missingSurface
        case invalidState
        case missingTarget
        case invalidBaseURL
        case invalidOrigin
        case invalidSession
    }

    static let loopbackHosts: Set<String> = ["127.0.0.1", "localhost", "::1", "[::1]"]
    static let maxSessionLength = 200

    let surfaceId: UUID
    let state: State
    let target: Target?

    /// Whether the overlay should be shown after this request, given whether it is shown now.
    func wantsConversation(currentlyOn: Bool) -> Bool {
        switch state {
        case .on: return true
        case .off: return false
        case .toggle: return !currentlyOn
        }
    }

    static func parse(_ params: [String: Any]) -> Result<TerminalConversationRequest, ParseError> {
        guard let raw = params["surface_id"] as? String, let surfaceId = UUID(uuidString: raw) else {
            return .failure(.missingSurface)
        }
        let stateRaw = (params["state"] as? String) ?? State.toggle.rawValue
        guard let state = State(rawValue: stateRaw) else { return .failure(.invalidState) }

        let hasAnyTarget = params["base_url"] != nil || params["origin"] != nil || params["session"] != nil
        guard hasAnyTarget else {
            return state == .on ? .failure(.missingTarget) : .success(.init(surfaceId: surfaceId, state: state, target: nil))
        }
        switch parseTarget(params) {
        case .failure(let error): return .failure(error)
        case .success(let target): return .success(.init(surfaceId: surfaceId, state: state, target: target))
        }
    }

    private static func parseTarget(_ params: [String: Any]) -> Result<Target, ParseError> {
        guard let raw = params["base_url"] as? String,
              let url = URL(string: raw),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host?.lowercased(), loopbackHosts.contains(host),
              url.user == nil, url.password == nil else {
            return .failure(.invalidBaseURL)
        }
        guard let origin = params["origin"] as? String,
              let originURL = URL(string: origin),
              let originScheme = originURL.scheme?.lowercased(), originScheme == "http" || originScheme == "https",
              originURL.host?.isEmpty == false,
              originURL.path.isEmpty || originURL.path == "/" else {
            return .failure(.invalidOrigin)
        }
        guard let session = params["session"] as? String,
              !session.isEmpty, session.count <= maxSessionLength,
              !session.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
            return .failure(.invalidSession)
        }
        return .success(Target(baseURL: url, origin: origin, sessionName: session))
    }
}
