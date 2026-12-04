import AppKit
import Bonsplit
import CmuxControlSocket
import Foundation
import Testing

#if canImport(cmux_DEV)
@testable import cmux_DEV
#elseif canImport(cmux)
@testable import cmux
#endif

/// Shared harness for the pane-layout socket and event suites: a registered
/// main window whose first workspace is split into two terminal panes.
@MainActor
private enum PaneLayoutTestHarness {
    static func v2Envelope(method: String, params: [String: Any] = [:]) throws -> [String: Any] {
        let request: [String: Any] = ["id": method, "method": method, "params": params]
        let requestData = try JSONSerialization.data(withJSONObject: request)
        let requestLine = try #require(String(data: requestData, encoding: .utf8))
        let raw = TerminalController.shared.handleSocketLine(requestLine)
        let responseData = try #require(raw.data(using: .utf8))
        return try #require(JSONSerialization.jsonObject(with: responseData) as? [String: Any])
    }

    static func v2Result(method: String, params: [String: Any] = [:]) throws -> [String: Any] {
        let envelope = try v2Envelope(method: method, params: params)
        if envelope["ok"] as? Bool != true {
            Issue.record("Expected \(method) to succeed: \(envelope)")
        }
        return try #require(envelope["result"] as? [String: Any])
    }

    static func errorCode(_ envelope: [String: Any]) -> String? {
        (envelope["error"] as? [String: Any])?["code"] as? String
    }

    /// Runs `body` with a registered window whose workspace has two panes.
    static func withSplitWorkspace(
        _ body: (Workspace, _ firstPane: PaneID, _ secondPane: PaneID) throws -> Void
    ) throws {
        let previousAppDelegate = AppDelegate.shared
        let previousManager = TerminalController.shared.activeTabManagerForCallerNotification()
        let appDelegate = AppDelegate()
        let manager = TabManager(autoWelcomeIfNeeded: false)
        AppDelegate.shared = appDelegate
        appDelegate.tabManager = manager
        TerminalController.shared.setActiveTabManager(manager)
        let windowId = appDelegate.registerMainWindowContextForTesting(tabManager: manager)
        defer {
            TerminalController.shared.setActiveTabManager(previousManager)
            appDelegate.unregisterMainWindowContextForTesting(windowId: windowId)
            appDelegate.forgetRecoverableMainWindowRoute(windowId: windowId)
            manager.tabs.forEach { $0.teardownAllPanels() }
            AppDelegate.shared = previousAppDelegate
        }

        let workspace = try #require(manager.tabs.first)
        let firstPanel = try #require(workspace.focusedPanelId)
        let firstPane = try #require(workspace.paneId(forPanelId: firstPanel))
        let secondPanel = try #require(workspace.newTerminalSplit(from: firstPanel, orientation: .horizontal, focus: false))
        let secondPane = try #require(workspace.paneId(forPanelId: secondPanel.id))
        try body(workspace, firstPane, secondPane)
    }

    /// Retained bus events with `name` for `workspace`.
    static func events(named name: String, workspace: Workspace) -> [[String: Any]] {
        CmuxEventBus.shared.flushEventLogForTesting()
        return CmuxEventBus.shared.retainedSnapshot().filter {
            $0["name"] as? String == name && $0["workspace_id"] as? String == workspace.id.uuidString
        }
    }
}

@Suite("pane.zoom socket method", .serialized)
struct PaneZoomSocketTests {
    @Test @MainActor
    func toggleOnOffDriveTheZoomedPane() throws {
        try PaneLayoutTestHarness.withSplitWorkspace { workspace, _, secondPane in
            let paneParams: [String: Any] = [
                "workspace_id": workspace.id.uuidString,
                "pane_id": secondPane.id.uuidString,
            ]

            let toggled = try PaneLayoutTestHarness.v2Result(method: "pane.zoom", params: paneParams)
            #expect(workspace.bonsplitController.zoomedPaneId == secondPane)
            #expect(toggled["zoomed"] as? Bool == true)
            #expect(toggled["zoomed_pane_id"] as? String == secondPane.id.uuidString)

            // `on` for the already-zoomed pane is a no-op, not a toggle.
            _ = try PaneLayoutTestHarness.v2Result(
                method: "pane.zoom",
                params: paneParams.merging(["state": "on"]) { $1 }
            )
            #expect(workspace.bonsplitController.zoomedPaneId == secondPane)

            let off = try PaneLayoutTestHarness.v2Result(
                method: "pane.zoom",
                params: ["workspace_id": workspace.id.uuidString, "state": "off"]
            )
            #expect(workspace.bonsplitController.zoomedPaneId == nil)
            #expect(off["zoomed"] as? Bool == false)
            #expect(off["zoomed_pane_id"] is NSNull)

            // `off` with nothing zoomed stays a no-op.
            _ = try PaneLayoutTestHarness.v2Result(
                method: "pane.zoom",
                params: ["workspace_id": workspace.id.uuidString, "state": "off"]
            )
            #expect(workspace.bonsplitController.zoomedPaneId == nil)

            _ = try PaneLayoutTestHarness.v2Result(
                method: "pane.zoom",
                params: paneParams.merging(["state": "on"]) { $1 }
            )
            #expect(workspace.bonsplitController.zoomedPaneId == secondPane)
            _ = try PaneLayoutTestHarness.v2Result(method: "pane.zoom", params: paneParams)
            #expect(workspace.bonsplitController.zoomedPaneId == nil)
        }
    }

    @Test @MainActor
    func surfaceIDTargetsItsPane() throws {
        try PaneLayoutTestHarness.withSplitWorkspace { workspace, firstPane, _ in
            let firstPanel = try #require(
                workspace.bonsplitController.selectedTab(inPane: firstPane)
                    .flatMap { workspace.panelIdFromSurfaceId($0.id) }
            )
            let result = try PaneLayoutTestHarness.v2Result(
                method: "pane.zoom",
                params: ["surface_id": firstPanel.uuidString, "state": "on"]
            )
            #expect(result["pane_id"] as? String == firstPane.id.uuidString)
            #expect(workspace.bonsplitController.zoomedPaneId == firstPane)
        }
    }

    @Test @MainActor
    func unknownPaneIsNotFound() throws {
        try PaneLayoutTestHarness.withSplitWorkspace { workspace, _, _ in
            let envelope = try PaneLayoutTestHarness.v2Envelope(
                method: "pane.zoom",
                params: ["workspace_id": workspace.id.uuidString, "pane_id": UUID().uuidString]
            )
            #expect(envelope["ok"] as? Bool == false)
            #expect(PaneLayoutTestHarness.errorCode(envelope) == "not_found")
            #expect(workspace.bonsplitController.zoomedPaneId == nil)
        }
    }

    @Test @MainActor
    func capabilitiesListThePaneLayoutMethods() throws {
        try PaneLayoutTestHarness.withSplitWorkspace { _, _, _ in
            let result = try PaneLayoutTestHarness.v2Result(method: "system.capabilities")
            let methods = Set(result["methods"] as? [String] ?? [])
            #expect(methods.contains("pane.zoom"))
            #expect(methods.contains("pane.set_split_ratio"))
        }
    }
}

@Suite("pane.set_split_ratio socket method and system.tree layout ids", .serialized)
struct SplitRatioSocketTests {
    @Test @MainActor
    func setsClampsAndRejectsUnknownSplits() throws {
        try PaneLayoutTestHarness.withSplitWorkspace { workspace, _, _ in
            let splitID = try #require(workspace.splitRatiosById().keys.first)
            let base: [String: Any] = [
                "workspace_id": workspace.id.uuidString,
                "split_id": splitID.uuidString,
            ]

            let set = try PaneLayoutTestHarness.v2Result(
                method: "pane.set_split_ratio",
                params: base.merging(["ratio": 0.3]) { $1 }
            )
            #expect(abs((workspace.splitRatiosById()[splitID] ?? 0) - 0.3) < 0.0001)
            #expect(abs((set["ratio"] as? Double ?? 0) - 0.3) < 0.0001)
            #expect(set["split_id"] as? String == splitID.uuidString)

            let low = try PaneLayoutTestHarness.v2Result(
                method: "pane.set_split_ratio",
                params: base.merging(["ratio": 0.01]) { $1 }
            )
            #expect((low["ratio"] as? Double ?? 0) >= 0.1 - 0.0001)
            #expect((workspace.splitRatiosById()[splitID] ?? 0) >= 0.1 - 0.0001)

            let high = try PaneLayoutTestHarness.v2Result(
                method: "pane.set_split_ratio",
                params: base.merging(["ratio": 5]) { $1 }
            )
            #expect((high["ratio"] as? Double ?? 1) <= 0.9 + 0.0001)

            let unknown = try PaneLayoutTestHarness.v2Envelope(
                method: "pane.set_split_ratio",
                params: ["workspace_id": workspace.id.uuidString, "split_id": UUID().uuidString, "ratio": 0.5]
            )
            #expect(PaneLayoutTestHarness.errorCode(unknown) == "not_found")

            let invalid = try PaneLayoutTestHarness.v2Envelope(
                method: "pane.set_split_ratio",
                params: base.merging(["ratio": "wide"]) { $1 }
            )
            #expect(PaneLayoutTestHarness.errorCode(invalid) == "invalid_params")
        }
    }

    @Test @MainActor
    func systemTreeEmitsSplitIDAndZoomedPane() throws {
        try PaneLayoutTestHarness.withSplitWorkspace { workspace, _, secondPane in
            let splitID = try #require(workspace.splitRatiosById().keys.first)
            // The app-side `system.tree` capture (the wire encoding of these
            // fields is pinned by the CmuxControlSocket package tests; the
            // end-to-end walk needs a real NSWindow in the window list).
            let capture = {
                TerminalController.shared.controlSystemTreeWorkspaceNode(
                    workspace: workspace,
                    index: 0,
                    selected: true,
                    dockStores: []
                )
            }

            let before = capture()
            guard case .split(_, _, _, _, let capturedSplitID)? = before.layout else {
                Issue.record("expected a split layout, got \(String(describing: before.layout))")
                return
            }
            #expect(capturedSplitID == splitID)
            #expect(before.zoomedPaneID == nil)

            _ = try PaneLayoutTestHarness.v2Result(
                method: "pane.zoom",
                params: ["pane_id": secondPane.id.uuidString, "state": "on"]
            )
            #expect(capture().zoomedPaneID == secondPane.id)

            // The emitted tree (split `id` included) still decodes as a
            // `--layout` node once its leaves carry surfaces.
            let layoutJSON = """
            {"id": "\(splitID.uuidString)", "direction": "horizontal", "split": 0.4, "children": [
              {"pane": {"surfaces": [{"type": "terminal"}]}},
              {"pane": {"surfaces": [{"type": "terminal"}]}}
            ]}
            """
            let decoded = try JSONDecoder().decode(CmuxLayoutNode.self, from: Data(layoutJSON.utf8))
            guard case .split(let split) = decoded else {
                Issue.record("expected a split node, got \(decoded)")
                return
            }
            #expect(split.split == 0.4)
            #expect(split.children.count == 2)
        }
    }
}

@Suite("Model-level pane layout events", .serialized)
struct ModelLayoutEventTests {
    @Test @MainActor
    func toggleSplitZoomPublishesZoomChanged() throws {
        try PaneLayoutTestHarness.withSplitWorkspace { workspace, _, secondPane in
            let panel = try #require(
                workspace.bonsplitController.selectedTab(inPane: secondPane)
                    .flatMap { workspace.panelIdFromSurfaceId($0.id) }
            )
            let baseline = PaneLayoutTestHarness.events(named: "pane.zoom_changed", workspace: workspace).count

            #expect(workspace.toggleSplitZoom(panelId: panel))
            var events = PaneLayoutTestHarness.events(named: "pane.zoom_changed", workspace: workspace)
            #expect(events.count == baseline + 1)
            let zoomPayload = try #require(events.last?["payload"] as? [String: Any])
            #expect(zoomPayload["pane_id"] as? String == secondPane.id.uuidString)
            #expect(zoomPayload["zoomed"] as? Bool == true)
            #expect(zoomPayload["origin"] as? String == "ui")

            #expect(workspace.clearSplitZoom())
            events = PaneLayoutTestHarness.events(named: "pane.zoom_changed", workspace: workspace)
            #expect(events.count == baseline + 2)
            let clearPayload = try #require(events.last?["payload"] as? [String: Any])
            #expect(clearPayload["pane_id"] is NSNull)
            #expect(clearPayload["previous_pane_id"] as? String == secondPane.id.uuidString)

            // A redundant clear publishes nothing.
            _ = workspace.clearSplitZoom()
            #expect(PaneLayoutTestHarness.events(named: "pane.zoom_changed", workspace: workspace).count == baseline + 2)

            // The socket path publishes through the same model hook.
            _ = try PaneLayoutTestHarness.v2Result(
                method: "pane.zoom",
                params: ["pane_id": secondPane.id.uuidString]
            )
            events = PaneLayoutTestHarness.events(named: "pane.zoom_changed", workspace: workspace)
            #expect(events.count == baseline + 3)
            #expect((events.last?["payload"] as? [String: Any])?["origin"] as? String == "socket")
        }
    }

    @Test @MainActor
    func dividerDragPublishesOneRatioEventAtDragEnd() throws {
        try PaneLayoutTestHarness.withSplitWorkspace { workspace, _, _ in
            let controller = workspace.bonsplitController
            let splitID = try #require(workspace.splitRatiosById().keys.first)
            let baseline = PaneLayoutTestHarness.events(named: "pane.split_ratio_changed", workspace: workspace).count

            controller.noteDividerDragSession(true)
            for position in [0.35, 0.4, 0.45, 0.62] {
                _ = controller.setDividerPosition(CGFloat(position), forSplit: splitID)
            }
            // Nothing is published mid-drag.
            #expect(PaneLayoutTestHarness.events(named: "pane.split_ratio_changed", workspace: workspace).count == baseline)
            controller.noteDividerDragSession(false)

            let events = PaneLayoutTestHarness.events(named: "pane.split_ratio_changed", workspace: workspace)
            #expect(events.count == baseline + 1)
            let payload = try #require(events.last?["payload"] as? [String: Any])
            #expect(payload["split_id"] as? String == splitID.uuidString)
            #expect(abs((payload["ratio"] as? Double ?? 0) - 0.62) < 0.0001)
            #expect(payload["origin"] as? String == "ui")

            // A drag that ends where it began publishes nothing.
            controller.noteDividerDragSession(true)
            controller.noteDividerDragSession(false)
            #expect(PaneLayoutTestHarness.events(named: "pane.split_ratio_changed", workspace: workspace).count == baseline + 1)
        }
    }

    @Test @MainActor
    func uiTabMoveBetweenPanesPublishesSurfaceMoved() throws {
        try PaneLayoutTestHarness.withSplitWorkspace { workspace, firstPane, secondPane in
            let controller = workspace.bonsplitController
            // A second tab in the first pane, so moving it leaves the pane alive.
            let extra = try #require(workspace.newTerminalSurface(inPane: firstPane, focus: false))
            let tabID = try #require(workspace.surfaceIdFromPanelId(extra.id))
            let baseline = PaneLayoutTestHarness.events(named: "surface.moved", workspace: workspace).count

            #expect(controller.moveTab(tabID, toPane: secondPane))

            let events = PaneLayoutTestHarness.events(named: "surface.moved", workspace: workspace)
            #expect(events.count == baseline + 1)
            let payload = try #require(events.last?["payload"] as? [String: Any])
            #expect(payload["surface_id"] as? String == extra.id.uuidString)
            #expect(payload["pane_id"] as? String == secondPane.id.uuidString)
            #expect(payload["from_pane_id"] as? String == firstPane.id.uuidString)
            #expect(payload["origin"] as? String == "ui")
        }
    }
}
