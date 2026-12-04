import CmuxSwiftRender
import Foundation
import Testing

#if canImport(cmux_DEV)
@testable import cmux_DEV
#elseif canImport(cmux)
@testable import cmux
#endif

/// The feed store is process-wide, so the suite runs serially and every test
/// uses its own key and removes it afterwards.
@Suite("Custom sidebar feeds", .serialized)
struct CustomSidebarFeedTests {
    private func uniqueKey(_ name: String) -> String {
        "test.\(name).\(UUID().uuidString.prefix(8))"
    }

    @Test("JSON objects convert to interpreter values with bools, ints and doubles kept apart")
    func jsonConversionKeepsScalarKinds() throws {
        let json = #"{"on": true, "n": 3, "x": 1.5, "s": "hi", "list": [false, null], "nested": {"k": 2}}"#
        let object = try JSONSerialization.jsonObject(with: Data(json.utf8))
        let value = CustomSidebarFeedStore.swiftValue(fromJSONObject: object)
        #expect(value == .object([
            "on": .bool(true),
            "n": .int(3),
            "x": .double(1.5),
            "s": .string("hi"),
            "list": .array([.bool(false), .null]),
            "nested": .object(["k": .int(2)]),
        ]))
    }

    @Test("A value pushed with sidebar.feed.set shows up as feeds.<key> in the sidebar data context")
    func pushedFeedReachesDataContext() throws {
        let key = uniqueKey("context")
        defer { CustomSidebarFeedStore.shared.remove(key) }
        let result = TerminalController.shared.v2SidebarFeedSet(params: [
            "key": key,
            "value": ["rows": [["name": "miles", "slot": 2]]],
        ])
        guard case .ok = result else {
            Issue.record("sidebar.feed.set failed: \(result)")
            return
        }

        let context = ContentView.customSidebarDataContext(
            workspaces: [],
            workspaceGroups: [],
            selectedWorkspaceId: nil,
            selectedWorkspaceTitle: "",
            totalUnreadCount: 0,
            now: Date()
        )
        let feeds = try #require(context["feeds"])
        #expect(feeds.member(key) == .object([
            "rows": .array([.object(["name": .string("miles"), "slot": .int(2)])]),
        ]))
    }

    @Test("sidebar.feed.clear removes only the named feed")
    func clearRemovesNamedFeed() {
        let keep = uniqueKey("keep")
        let drop = uniqueKey("drop")
        defer {
            CustomSidebarFeedStore.shared.remove(keep)
            CustomSidebarFeedStore.shared.remove(drop)
        }
        _ = TerminalController.shared.v2SidebarFeedSet(params: ["key": keep, "value": 1])
        _ = TerminalController.shared.v2SidebarFeedSet(params: ["key": drop, "value": 2])

        _ = TerminalController.shared.v2SidebarFeedClear(params: ["key": drop])

        let snapshot = CustomSidebarFeedStore.shared.snapshot()
        #expect(snapshot[keep] == .int(1))
        #expect(snapshot[drop] == nil)
    }

    @Test("Invalid keys and missing or oversized values are rejected without storing anything", arguments: [
        ["key": "", "value": 1] as [String: Any],
        ["key": "has space", "value": 1],
        ["key": String(repeating: "k", count: 129), "value": 1],
        ["key": "test.novalue"],
        ["key": "test.toolarge", "value": String(repeating: "x", count: CustomSidebarFeedStore.maxValueBytes + 1)],
    ])
    func rejectsBadInput(params: [String: Any]) {
        let before = CustomSidebarFeedStore.shared.snapshot().count
        let result = TerminalController.shared.v2SidebarFeedSet(params: params)
        guard case .err(let code, _, _) = result else {
            Issue.record("expected an error for \(params.keys.sorted())")
            return
        }
        #expect(code == "invalid_params")
        #expect(CustomSidebarFeedStore.shared.snapshot().count == before)
    }

    @Test("The store refuses a new key past its limit but still updates existing keys")
    func storeEnforcesKeyLimit() {
        let store = CustomSidebarFeedStore()
        for i in 0..<CustomSidebarFeedStore.maxKeys {
            #expect(store.set("k\(i)", value: .int(i)))
        }
        #expect(!store.set("one-too-many", value: .int(0)))
        #expect(store.set("k0", value: .string("updated")))
        #expect(store.snapshot()["k0"] == .string("updated"))
        #expect(store.remove(nil) == CustomSidebarFeedStore.maxKeys)
    }

    @Test("sidebar.statusbar.set stores the sidebar name and clamps the height")
    func statusBarSetClampsHeight() {
        let defaults = UserDefaults.standard
        let oldName = defaults.object(forKey: CustomStatusBarDefaults.sidebarNameKey)
        let oldHeight = defaults.object(forKey: CustomStatusBarDefaults.heightKey)
        defer {
            defaults.set(oldName, forKey: CustomStatusBarDefaults.sidebarNameKey)
            defaults.set(oldHeight, forKey: CustomStatusBarDefaults.heightKey)
        }

        _ = TerminalController.shared.v2SidebarStatusBarSet(params: ["name": " cockpit-status ", "height": 9999])

        #expect(defaults.string(forKey: CustomStatusBarDefaults.sidebarNameKey) == "cockpit-status")
        #expect(defaults.double(forKey: CustomStatusBarDefaults.heightKey) == CustomStatusBarDefaults.heightRange.upperBound)
    }
}
