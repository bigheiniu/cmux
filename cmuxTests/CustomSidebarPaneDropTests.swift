import AppKit
import CmuxRemoteSession
import Bonsplit
import Foundation
import Testing

#if canImport(cmux_DEV)
@testable import cmux_DEV
#elseif canImport(cmux)
@testable import cmux
#endif

/// `PaneDropRouting.zone(for:)` inverts `destination(targetPane:zone:)` for
/// the Bonsplit drop path, which only carries a destination.
@MainActor
@Suite struct PaneDropRoutingZoneInverseTests {
    @Test func everyZoneRoundTripsThroughItsDestination() {
        let pane = PaneID()
        for zone in [DropZone.center, .left, .right, .top, .bottom] {
            let destination = PaneDropRouting.destination(targetPane: pane, zone: zone)
            #expect(PaneDropRouting.zone(for: destination) == zone)
        }
    }

    @Test func zonesHaveStableWireNames() {
        #expect([DropZone.center, .left, .right, .top, .bottom].map(PaneDropRouting.wireName(for:))
            == ["center", "left", "right", "top", "bottom"])
    }
}

/// The custom-sidebar drag capability resolves to its source while live and
/// is retired by an accepted drop.
@MainActor
@Suite struct CustomSidebarPaneDragPayloadTests {
    private func resolver(
        tabRegistry: TabDragTransferRegistry,
        payloads: CustomSidebarPaneDragRegistry
    ) -> PaneTransferSourceResolver {
        PaneTransferSourceResolver(
            vaultSessionRegistry: { nil },
            tabTransferRegistry: { tabRegistry },
            filePreview: { _ in nil },
            surfaceResource: { _ in nil },
            surfaceIsLive: { _ in false },
            workspaceMerge: { _ in nil },
            chiefConversation: { _ in nil },
            canonicalChief: { _ in nil },
            customSidebarPayload: { payloads.entry(id: $0) },
            discardCustomSidebarPayload: { payloads.discard(id: $0) }
        )
    }

    @Test func aRegisteredDragResolvesAndAnAcceptedDropRetiresIt() throws {
        let tabRegistry = TabDragTransferRegistry()
        let payloads = CustomSidebarPaneDragRegistry()
        let drag = try #require(CustomSidebarPaneDragPayload(
            sidebar: "cockpit", payload: #"{"session":"main"}"#, registry: payloads
        ))
        let registration = try #require(drag.register(with: tabRegistry))
        payloads.retainLease(registration, in: tabRegistry, for: drag.dragID)
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("CustomSidebarPaneDragPayloadTests.\(UUID().uuidString)"))
        pasteboard.clearContents()
        defer {
            tabRegistry.end(registration)
            pasteboard.clearContents()
        }
        #expect(registration.write(to: pasteboard))

        let resolver = resolver(tabRegistry: tabRegistry, payloads: payloads)
        let transfer = try #require(resolver.transfer(from: pasteboard))
        #expect(transfer.tabId == drag.dragID)
        let expected = PaneTransferSourceResolver.Source.customSidebarPayload(
            sidebar: "cockpit", payload: #"{"session":"main"}"#
        )
        #expect(resolver.source(for: transfer) == expected)
        #expect(resolver.registeredSource(id: drag.dragID, pasteboard: pasteboard) == expected)

        resolver.finishAcceptedDrop(expected, id: drag.dragID, pasteboard: pasteboard)
        #expect(payloads.entry(id: drag.dragID) == nil)
        #expect(resolver.registeredSource(id: drag.dragID, pasteboard: pasteboard) == nil)
        // The capability itself is revoked, so the drag no longer routes.
        #expect(resolver.transfer(from: pasteboard) == nil)
    }

    @Test func aStaleIdResolvesToNothing() {
        let payloads = CustomSidebarPaneDragRegistry()
        let resolver = resolver(tabRegistry: TabDragTransferRegistry(), payloads: payloads)
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("CustomSidebarPaneDragPayloadTests.\(UUID().uuidString)"))
        pasteboard.clearContents()
        #expect(resolver.registeredSource(id: UUID(), pasteboard: pasteboard) == nil)
    }

    @Test func emptyAndOversizedPayloadsAreRefused() {
        let payloads = CustomSidebarPaneDragRegistry()
        #expect(CustomSidebarPaneDragPayload(sidebar: "s", payload: "", registry: payloads) == nil)
        let huge = String(repeating: "x", count: CustomSidebarPaneDragPayload.maxPayloadBytes + 1)
        #expect(CustomSidebarPaneDragPayload(sidebar: "s", payload: huge, registry: payloads) == nil)
    }
}

/// Dropping a custom-sidebar payload on a workspace pane publishes exactly one
/// `sidebar.pane_drop` event and builds nothing; other pane owners decline it.
@MainActor
@Suite(.serialized) struct PaneDropContainerCustomSidebarTests {
    private func events(sidebar: String) -> [[String: Any]] {
        CmuxEventBus.shared.flushEventLogForTesting()
        return CmuxEventBus.shared.retainedSnapshot().filter {
            $0["name"] as? String == "sidebar.pane_drop"
                && ($0["payload"] as? [String: Any])?["sidebar"] as? String == sidebar
        }
    }

    @Test func portalDropPublishesOneEventWithZonePaneAndSurface() throws {
        CmuxEventBus.shared.resetForTesting()
        defer { CmuxEventBus.shared.resetForTesting() }
        let workspace = Workspace()
        defer { for panel in workspace.panels.values { panel.close() } }
        let pane = try #require(workspace.bonsplitController.focusedPaneId)
        let surface = try #require(workspace.selectedPanelForPaneDrop(in: pane)?.panelId)
        let panesBefore = workspace.bonsplitController.allPaneIds.count
        let panelsBefore = workspace.panels.count
        let sidebar = "portal-\(UUID().uuidString)"

        let dragID = UUID()
        #expect(workspace.performPortalPaneDrop(
            tabId: dragID,
            sourcePaneId: dragID,
            targetPane: pane,
            zone: .right,
            source: .customSidebarPayload(sidebar: sidebar, payload: #"{"session":"a"}"#)
        ))

        let published = events(sidebar: sidebar)
        #expect(published.count == 1)
        let payload = try #require(published.first?["payload"] as? [String: Any])
        #expect(payload["payload"] as? String == #"{"session":"a"}"#)
        #expect(payload["workspace_id"] as? String == workspace.id.uuidString)
        #expect(payload["pane_id"] as? String == pane.id.uuidString)
        #expect(payload["surface_id"] as? String == surface.uuidString)
        #expect(payload["zone"] as? String == "right")
        #expect(published.first?["category"] as? String == "sidebar")
        // Event-only: the drop builds no panes or surfaces.
        #expect(workspace.bonsplitController.allPaneIds.count == panesBefore)
        #expect(workspace.panels.count == panelsBefore)
    }

    @Test func bonsplitDropPublishesTheZoneAndRetiresTheDrag() throws {
        CmuxEventBus.shared.resetForTesting()
        defer { CmuxEventBus.shared.resetForTesting() }
        let workspace = Workspace()
        defer { for panel in workspace.panels.values { panel.close() } }
        let pane = try #require(workspace.bonsplitController.focusedPaneId)
        let sidebar = "bonsplit-\(UUID().uuidString)"
        let drag = try #require(CustomSidebarPaneDragPayload(sidebar: sidebar, payload: "p"))
        defer { CustomSidebarPaneDragRegistry.shared.discard(id: drag.dragID) }

        #expect(workspace.handleExternalTabDrop(BonsplitController.ExternalTabDropRequest(
            tabId: TabID(uuid: drag.dragID),
            sourcePaneId: PaneID(id: drag.dragID),
            destination: .split(targetPane: pane, orientation: .vertical, insertFirst: false)
        )))

        let published = events(sidebar: sidebar)
        #expect(published.count == 1)
        let payload = try #require(published.first?["payload"] as? [String: Any])
        #expect(payload["zone"] as? String == "bottom")
        #expect(payload["pane_id"] as? String == pane.id.uuidString)
        #expect(CustomSidebarPaneDragRegistry.shared.entry(id: drag.dragID) == nil)
        #expect(workspace.bonsplitController.allPaneIds.count == 1)
    }

    @Test func aPaneOutsideTheWorkspaceIsDeclined() {
        CmuxEventBus.shared.resetForTesting()
        defer { CmuxEventBus.shared.resetForTesting() }
        let workspace = Workspace()
        defer { for panel in workspace.panels.values { panel.close() } }
        let sidebar = "foreign-\(UUID().uuidString)"
        #expect(!workspace.performCustomSidebarPayloadDrop(
            sidebar: sidebar, payload: "p",
            destination: .insert(targetPane: PaneID(), targetIndex: nil)
        ))
        #expect(events(sidebar: sidebar).isEmpty)
    }

    @Test func dockAndRemoteTmuxMirrorDecline() {
        let source = PaneTransferSourceResolver.Source.customSidebarPayload(sidebar: "s", payload: "p")
        let id = UUID()
        let transfer = PaneDragTransfer(
            tabId: id, sourcePaneId: id,
            sourceProcessId: Int32(ProcessInfo.processInfo.processIdentifier)
        )

        let dock = DockSplitStore(
            workspaceId: UUID(),
            baseDirectoryProvider: { nil },
            browserAvailabilityProvider: { true }
        )
        #expect(!dock.canPerformPortalPaneDrop(transfer, source: source))
        #expect(!dock.performPortalPaneDrop(
            tabId: id, sourcePaneId: id, targetPane: PaneID(), zone: .center, source: source
        ))

        let connection = RemoteTmuxControlConnection(
            host: RemoteTmuxHost(destination: "user@host"), sessionName: "custom-sidebar-drop"
        )
        let mirror = RemoteTmuxWindowMirror(
            windowId: 0,
            panelId: UUID(),
            connection: connection,
            layout: RemoteTmuxLayoutNode(width: 80, height: 24, x: 0, y: 0, content: .pane(1)),
            makePanel: { _ in nil }
        )
        defer { mirror.teardown() }
        #expect(!mirror.canPerformPortalPaneDrop(transfer, source: source))
        #expect(!mirror.performPortalPaneDrop(
            tabId: id, sourcePaneId: id, targetPane: PaneID(), zone: .center, source: source
        ))
    }
}
