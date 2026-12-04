import Bonsplit
import Foundation

/// Publishes the drop of a custom-sidebar node (`.dragPayload(...)`) on a pane.
///
/// The app builds no panes for this source: the sidebar's owner (a feeder
/// script on `cmux events`) decides what a drop means and acts through the
/// socket. Both drop paths land here: the portal path (terminal panes) and the
/// Bonsplit SwiftUI path, which only knows the destination, so the zone is
/// recovered with ``PaneDropRouting/zone(for:)``.
enum CustomSidebarPaneDropEvent {
    static let name = "sidebar.pane_drop"

    /// The event payload. `surface_id` is `NSNull` when the pane has no
    /// selected surface.
    static func payload(
        sidebar: String,
        payload: String,
        workspaceId: UUID,
        paneId: UUID,
        surfaceId: UUID?,
        zone: DropZone
    ) -> [String: Any] {
        [
            "sidebar": sidebar,
            "payload": payload,
            "workspace_id": workspaceId.uuidString,
            "pane_id": paneId.uuidString,
            "surface_id": surfaceId?.uuidString ?? NSNull(),
            "zone": PaneDropRouting.wireName(for: zone),
        ]
    }
}

extension Workspace {
    func canPerformCustomSidebarPayloadDrop(sidebar _: String) -> Bool {
        !isRetiredFromOwningTabManager
    }

    func performCustomSidebarPayloadDrop(
        sidebar: String,
        payload: String,
        destination: BonsplitController.ExternalTabDropRequest.Destination
    ) -> Bool {
        publishCustomSidebarPaneDrop(
            sidebar: sidebar,
            payload: payload,
            destination: destination,
            eventBus: .shared
        )
    }

    /// Returns true once the event is published so the drop is consumed and
    /// never falls through to the terminal's text paste; false for a pane
    /// this workspace does not own.
    @discardableResult
    func publishCustomSidebarPaneDrop(
        sidebar: String,
        payload: String,
        destination: BonsplitController.ExternalTabDropRequest.Destination,
        eventBus: CmuxEventBus
    ) -> Bool {
        let paneId: PaneID
        switch destination {
        case .insert(let pane, _), .split(let pane, _, _):
            paneId = pane
        }
        guard bonsplitController.allPaneIds.contains(paneId) else { return false }
        let surfaceId = selectedPanelForPaneDrop(in: paneId)?.panelId
        eventBus.publish(
            name: CustomSidebarPaneDropEvent.name,
            category: "sidebar",
            source: "sidebar.drag",
            workspaceId: id.uuidString,
            surfaceId: surfaceId?.uuidString,
            paneId: paneId.id.uuidString,
            payload: CustomSidebarPaneDropEvent.payload(
                sidebar: sidebar,
                payload: payload,
                workspaceId: id,
                paneId: paneId.id,
                surfaceId: surfaceId,
                zone: PaneDropRouting.zone(for: destination)
            )
        )
        return true
    }
}
