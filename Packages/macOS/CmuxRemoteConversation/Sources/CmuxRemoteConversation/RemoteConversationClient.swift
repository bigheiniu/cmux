import Foundation

/// HTTP client for the bmux-mobile API over a loopback forward.
struct RemoteConversationClient: Sendable {
    enum Failure: Error, Equatable {
        case warming
        case notFound
        case signInExpired
        case http(Int, String)
        case unreachable(String)
        case undecodable
    }

    let target: RemoteConversationTarget
    private let session: URLSession

    init(target: RemoteConversationTarget) {
        self.target = target
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 30
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.waitsForConnectivity = false
        session = URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
    }

    func invalidate() { session.invalidateAndCancel() }

    /// Path segments are percent-encoded one by one: session keys hold `$` and `@`.
    static func url(_ target: RemoteConversationTarget, path: [String], query: [(String, String)] = []) -> URL {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        var c = URLComponents(url: target.baseURL, resolvingAgainstBaseURL: false) ?? URLComponents()
        let base = c.percentEncodedPath.hasSuffix("/") ? String(c.percentEncodedPath.dropLast()) : c.percentEncodedPath
        c.percentEncodedPath = base + "/" + path.map { $0.addingPercentEncoding(withAllowedCharacters: allowed) ?? $0 }.joined(separator: "/")
        c.queryItems = query.isEmpty ? nil : query.map { URLQueryItem(name: $0.0, value: $0.1) }
        return c.url ?? target.baseURL
    }

    func resolveKey() async throws -> String {
        let data = try await get(Self.url(target, path: ["api", "sessions"]))
        guard let r = try? JSONDecoder().decode(SessionsResponse.self, from: data) else { throw Failure.undecodable }
        if r.warming { throw Failure.warming }
        guard let s = r.sessions.first(where: { $0.name == target.sessionName }) else { throw Failure.notFound }
        return s.key
    }

    func conversation(key: String, before: Int? = nil, limit: Int = 60) async throws -> ConversationPage {
        var query = [("limit", String(limit))]
        if let before { query.append(("before", String(before))) }
        let data = try await get(Self.url(target, path: ["api", "s", key, "conversation"], query: query))
        guard let page = try? JSONDecoder().decode(ConversationPage.self, from: data) else { throw Failure.undecodable }
        return page
    }

    func send(key: String, text: String) async -> SendOutcome {
        var req = URLRequest(url: Self.url(target, path: ["api", "s", key, "send"]))
        req.httpMethod = "POST"
        req.timeoutInterval = 20
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(target.origin, forHTTPHeaderField: "Origin")
        let body: [String: String] = ["text": text, "client_id": UUID().uuidString.lowercased(), "via": "type"]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        do {
            let (data, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse else { return .failed(reason: "no response", retryable: true) }
            return SendOutcome.from(status: http.statusCode, contentType: http.value(forHTTPHeaderField: "Content-Type"), body: data)
        } catch let error as URLError {
            return SendOutcome.from(transportError: error)
        } catch {
            return .failed(reason: "cannot connect", retryable: true)
        }
    }

    /// `POST /api/s/{key}/key`: one allowed key (Escape stops Claude).
    func sendKey(key: String, name: String) async -> Bool {
        var req = URLRequest(url: Self.url(target, path: ["api", "s", key, "key"]))
        req.httpMethod = "POST"
        req.timeoutInterval = 10
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(target.origin, forHTTPHeaderField: "Origin")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["key": name, "confirm": false] as [String: Any])
        guard let (_, response) = try? await session.data(for: req), let http = response as? HTTPURLResponse else { return false }
        return http.statusCode == 200
    }

    private func get(_ url: URL) async throws -> Data {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(from: url)
        } catch let error as URLError {
            throw Failure.unreachable(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else { throw Failure.unreachable("no response") }
        let type = http.value(forHTTPHeaderField: "Content-Type")
        guard ResponseCheck.isServerJSON(status: http.statusCode, contentType: type) else { throw Failure.signInExpired }
        switch http.statusCode {
        case 200: return data
        case 503: throw Failure.warming
        case 404: throw Failure.notFound
        default: throw Failure.http(http.statusCode, ResponseCheck.reason(data) ?? "")
        }
    }
}

/// A redirect means the answer is not from bmux-mobile; surface it instead of following.
private final class NoRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        nil
    }
}
