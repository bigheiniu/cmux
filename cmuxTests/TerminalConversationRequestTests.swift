import Foundation
import Testing

#if canImport(cmux_DEV)
@testable import cmux_DEV
#elseif canImport(cmux)
@testable import cmux
#endif

@Suite("Terminal conversation mode requests")
struct TerminalConversationRequestTests {
    private let surface = "6F1C2D3E-4A5B-4C6D-8E9F-0A1B2C3D4E5F"
    private var target: [String: Any] {
        [
            "base_url": "http://127.0.0.1:8790",
            "origin": "https://example.tunnels.test",
            "session": "rufus-sft",
        ]
    }

    @Test("An on request carries a loopback target")
    func onWithTarget() throws {
        var params = target
        params["surface_id"] = surface
        params["state"] = "on"
        let request = try TerminalConversationRequest.parse(params).get()
        #expect(request.surfaceId == UUID(uuidString: surface))
        #expect(request.state == .on)
        #expect(request.target == .init(
            baseURL: URL(string: "http://127.0.0.1:8790")!,
            origin: "https://example.tunnels.test",
            sessionName: "rufus-sft"
        ))
    }

    @Test("State defaults to toggle, and off needs no target")
    func toggleAndOff() throws {
        var params = target
        params["surface_id"] = surface
        #expect(try TerminalConversationRequest.parse(params).get().state == .toggle)
        let off = try TerminalConversationRequest.parse(["surface_id": surface, "state": "off"]).get()
        #expect(off.target == nil)
    }

    @Test("Toggle resolves against the current state")
    func toggleResolution() throws {
        let toggle = try TerminalConversationRequest.parse(["surface_id": surface, "state": "toggle"]).get()
        #expect(toggle.wantsConversation(currentlyOn: false))
        #expect(!toggle.wantsConversation(currentlyOn: true))
    }

    @Test("On without a target is rejected")
    func onNeedsTarget() {
        let result = TerminalConversationRequest.parse(["surface_id": surface, "state": "on"])
        #expect(result == .failure(.missingTarget))
    }

    @Test("Bad surface or state is rejected")
    func badSurfaceOrState() {
        #expect(TerminalConversationRequest.parse(["state": "on"]) == .failure(.missingSurface))
        #expect(TerminalConversationRequest.parse(["surface_id": "nope"]) == .failure(.missingSurface))
        #expect(TerminalConversationRequest.parse(["surface_id": surface, "state": "maybe"]) == .failure(.invalidState))
    }

    @Test("Only loopback http(s) base URLs are accepted", arguments: [
        "http://10.0.0.5:8790",
        "https://example.com",
        "file:///etc/passwd",
        "http://user:pw@127.0.0.1:8790",
        "not a url",
    ])
    func rejectsNonLoopback(_ baseURL: String) {
        var params = target
        params["surface_id"] = surface
        params["base_url"] = baseURL
        #expect(TerminalConversationRequest.parse(params) == .failure(.invalidBaseURL))
    }

    @Test("Origin must be a bare http(s) origin")
    func rejectsBadOrigin() {
        for origin in ["", "ftp://x", "https://x/path"] {
            var params = target
            params["surface_id"] = surface
            params["origin"] = origin
            #expect(TerminalConversationRequest.parse(params) == .failure(.invalidOrigin))
        }
    }

    @Test("Session names are non-empty, bounded and free of control characters")
    func rejectsBadSession() {
        for session in ["", "a\nb", String(repeating: "x", count: TerminalConversationRequest.maxSessionLength + 1)] {
            var params = target
            params["surface_id"] = surface
            params["session"] = session
            #expect(TerminalConversationRequest.parse(params) == .failure(.invalidSession))
        }
    }
}
