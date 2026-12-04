import Bonsplit
import CmuxControlSocket
import Foundation

/// Model-level layout events (`pane.zoom_changed`, `pane.split_ratio_changed`,
/// and `surface.moved` for UI tab drags) plus the shared zoom state machine
/// behind `pane.zoom`.
///
/// Socket-mapped events (`CmuxSocketEventMapper`) only fire for socket calls,
/// so a controller that mirrors the pane tree lost every divider drag, zoom
/// toggle and tab drag the user made in the UI. These publish from the model
/// instead, whatever the entrypoint.
extension Workspace {
    /// The `origin` field for a layout event: `socket` while a socket or
    /// automation command is dispatching on this thread, `ui` otherwise.
    static var paneLayoutEventOrigin: String {
        TerminalController.shouldSuppressSocketCommandActivation() ? "socket" : "ui"
    }

    // MARK: - Zoom

    /// The outcome of ``setSplitZoom(_:paneId:)``.
    enum SplitZoomOutcome: Equatable {
        /// The request was applied or already satisfied.
        case applied(zoomedPaneId: UUID?)
        /// Zooming was requested in a single-pane layout.
        case singlePane
    }

    /// Applies a `pane.zoom` transition to `paneId` through the same
    /// ``toggleSplitZoom(panelId:)`` path the zoom shortcut and the tab
    /// context menu use, so portals and focus reconcile identically.
    func setSplitZoom(_ state: ControlPaneZoomState, paneId: PaneID) -> SplitZoomOutcome {
        let zoomed = bonsplitController.zoomedPaneId
        switch state {
        case .off:
            if let zoomed { toggleSplitZoom(inPane: zoomed) }
        case .on:
            if zoomed != paneId {
                guard toggleSplitZoom(inPane: paneId) else { return .singlePane }
            }
        case .toggle:
            guard toggleSplitZoom(inPane: paneId) else { return .singlePane }
        }
        publishSplitZoomChangeIfNeeded()
        return .applied(zoomedPaneId: bonsplitController.zoomedPaneId?.id)
    }

    /// Toggles zoom on a pane through its selected panel, falling back to the
    /// bare Bonsplit toggle for a pane with no panel.
    @discardableResult
    private func toggleSplitZoom(inPane paneId: PaneID) -> Bool {
        if let tab = bonsplitController.selectedTab(inPane: paneId),
           let panelId = panelIdFromSurfaceId(tab.id) {
            return toggleSplitZoom(panelId: panelId)
        }
        let toggled = bonsplitController.togglePaneZoom(inPane: paneId)
        publishSplitZoomChangeIfNeeded()
        return toggled
    }

    /// Publishes `pane.zoom_changed` when the zoomed pane differs from the
    /// last one published. Idempotent, so every zoom mutation site (and the
    /// implicit unzoom when the zoomed pane closes) may call it.
    func publishSplitZoomChangeIfNeeded() {
        let current = bonsplitController.zoomedPaneId?.id
        guard current != lastPublishedSplitZoomPaneId else { return }
        let previous = lastPublishedSplitZoomPaneId
        lastPublishedSplitZoomPaneId = current
        CmuxEventBus.shared.publish(
            name: "pane.zoom_changed",
            category: "pane",
            source: "workspace.layout",
            workspaceId: id.uuidString,
            paneId: current?.uuidString,
            payload: [
                "workspace_id": id.uuidString,
                "pane_id": current?.uuidString ?? NSNull(),
                "previous_pane_id": previous?.uuidString ?? NSNull(),
                "zoomed": current != nil,
                "origin": Self.paneLayoutEventOrigin,
            ]
        )
    }

    // MARK: - Split ratios

    /// Every split's divider position, keyed by Bonsplit split id.
    func splitRatiosById() -> [UUID: Double] {
        var ratios: [UUID: Double] = [:]
        func walk(_ node: ExternalTreeNode) {
            guard case .split(let split) = node else { return }
            if let splitId = UUID(uuidString: split.id) {
                ratios[splitId] = split.dividerPosition
            }
            walk(split.first)
            walk(split.second)
        }
        walk(bonsplitController.treeSnapshot())
        return ratios
    }

    /// Records the ratios at the start of a divider drag session.
    func beginSplitRatioChangeTracking() {
        dividerDragStartRatios = splitRatiosById()
    }

    /// Publishes one `pane.split_ratio_changed` per split whose divider moved
    /// since ``beginSplitRatioChangeTracking()``. Called once on drag end, so
    /// a drag yields one event per moved divider rather than one per frame.
    func finishSplitRatioChangeTracking() {
        guard let start = dividerDragStartRatios else { return }
        dividerDragStartRatios = nil
        let current = splitRatiosById()
        for splitId in current.keys.sorted(by: { $0.uuidString < $1.uuidString }) {
            guard let ratio = current[splitId] else { continue }
            let previous = start[splitId]
            if let previous, abs(previous - ratio) < 0.0001 { continue }
            publishSplitRatioChanged(splitId: splitId, ratio: ratio, previousRatio: previous)
        }
    }

    /// Publishes `pane.split_ratio_changed` for one split.
    func publishSplitRatioChanged(splitId: UUID, ratio: Double, previousRatio: Double?) {
        CmuxEventBus.shared.publish(
            name: "pane.split_ratio_changed",
            category: "pane",
            source: "workspace.layout",
            workspaceId: id.uuidString,
            payload: [
                "workspace_id": id.uuidString,
                "split_id": splitId.uuidString,
                "ratio": ratio,
                "previous_ratio": previousRatio ?? NSNull(),
                "origin": Self.paneLayoutEventOrigin,
            ]
        )
    }

    // MARK: - Tab moves

    /// Publishes `surface.moved` for a tab the user moved in the UI (tab drag
    /// onto another pane, drag to a pane edge, or a drop from another
    /// workspace). Socket moves already publish `surface.moved` through
    /// `CmuxSocketEventMapper`, so this stays silent while a socket command is
    /// dispatching to avoid a duplicate.
    func publishUISurfaceMoved(
        surfaceId: UUID,
        toPane paneId: PaneID?,
        fromPane sourcePaneId: PaneID?,
        split: Bool
    ) {
        guard !TerminalController.shouldSuppressSocketCommandActivation() else { return }
        CmuxEventBus.shared.publish(
            name: "surface.moved",
            category: "surface",
            source: "workspace.layout",
            workspaceId: id.uuidString,
            surfaceId: surfaceId.uuidString,
            paneId: paneId?.id.uuidString,
            payload: [
                "workspace_id": id.uuidString,
                "surface_id": surfaceId.uuidString,
                "pane_id": paneId?.id.uuidString ?? NSNull(),
                "from_pane_id": sourcePaneId?.id.uuidString ?? NSNull(),
                "split": split,
                "origin": "ui",
            ]
        )
    }
}
