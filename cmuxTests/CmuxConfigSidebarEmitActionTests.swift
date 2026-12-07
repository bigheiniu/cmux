import Foundation
import Testing

#if canImport(cmux_DEV)
@testable import cmux_DEV
#elseif canImport(cmux)
@testable import cmux
#endif

/// `"type": "sidebarEmit"` config actions send a value to a custom sidebar's
/// feed owner, the same event `cmux rpc sidebar.feed.emit` publishes, so a
/// shortcut can drive a JS sidebar (e.g. switch the cockpit to its Docs mode).
struct CmuxConfigSidebarEmitActionTests {
    private func decode(_ json: String) throws -> CmuxConfigFile {
        try JSONDecoder().decode(CmuxConfigFile.self, from: Data(json.utf8))
    }

    @Test func decodesFeedValueAndFocus() throws {
        let config = try decode("""
        {
          "actions": {
            "cockpit.docs": {
              "type": "sidebarEmit", "feed": "cockpit", "value": "mode:toggle",
              "focusSidebar": true, "title": "Cockpit: Docs", "shortcut": "cmd+shift+j"
            },
            "plain": { "type": "sidebarEmit", "feed": "my-feed_1", "value": "refresh" }
          }
        }
        """)
        let docs = try #require(config.actions["cockpit.docs"]?.action)
        let docsPayload = try #require(CmuxSidebarEmitPayload(feed: "cockpit", value: "mode:toggle", focusSidebar: true))
        #expect(docs == .sidebarEmit(docsPayload))
        let plain = try #require(config.actions["plain"]?.action)
        let plainPayload = try #require(CmuxSidebarEmitPayload(feed: "my-feed_1", value: "refresh", focusSidebar: false))
        #expect(plain == .sidebarEmit(plainPayload))
    }

    @Test(arguments: [
        #"{ "type": "sidebarEmit", "value": "x" }"#,
        #"{ "type": "sidebarEmit", "feed": "cockpit" }"#,
        #"{ "type": "sidebarEmit", "feed": "cockpit", "value": "" }"#,
        #"{ "type": "sidebarEmit", "feed": "bad key", "value": "x" }"#,
        #"{ "type": "sidebarEmit", "feed": "cockpit", "value": "a\u0007b" }"#,
        #"{ "type": "sidebarEmit", "feed": "cockpit", "value": "   " }"#,
    ])
    func rejectsMalformedSidebarEmitActions(_ action: String) {
        #expect(throws: (any Error).self) {
            try decode(#"{ "actions": { "bad": "# + action + " } }")
        }
    }

    @Test func encodeDecodeRoundTrip() throws {
        let payload = try #require(CmuxSidebarEmitPayload(feed: "cockpit", value: "mode:docs", focusSidebar: true))
        let original = CmuxConfigActionDefinition(action: .sidebarEmit(payload), title: "Docs")
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(CmuxConfigActionDefinition.self, from: data)
        #expect(decoded.action == .sidebarEmit(payload))
    }

    @Test func publishesTheSameEventAsTheSocketMethod() throws {
        let payload = try #require(CmuxSidebarEmitPayload(feed: "cockpit", value: "mode:toggle", focusSidebar: false))
        #expect(payload.eventPayload["key"] as? String == "cockpit")
        #expect(payload.eventPayload["value"] as? String == "mode:toggle")
    }

    @Test func onlyTheGlobalConfigMayDeclareOne() throws {
        // Like setting actions: a project's cmux.json must not be able to
        // drive a sidebar's owner (which may act on a remote host).
        let payload = try #require(CmuxSidebarEmitPayload(feed: "cockpit", value: "x", focusSidebar: false))
        let action = CmuxSurfaceTabBarButtonAction.sidebarEmit(payload)
        #expect(action.requiresGlobalConfigSource)
        #expect(!CmuxSurfaceTabBarButtonAction.command("ls").requiresGlobalConfigSource)
    }
}
