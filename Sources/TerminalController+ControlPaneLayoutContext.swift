import Bonsplit
import CmuxControlSocket
import Foundation

/// `pane.zoom` and `pane.set_split_ratio` witnesses. The coordinator owns
/// param parsing, clamping and response shaping; these resolve the workspace
/// and pane and apply the change through the same `Workspace` paths the UI
/// uses, so the model-level layout events fire for both.
extension TerminalController {
    /// The workspace a pane-layout request targets: the explicit
    /// `workspace_id`, else the workspace owning `pane_id`/`surface_id`, else
    /// the TabManager's selected workspace. Window-Dock ids resolve to nil:
    /// Dock panes are not part of the workspace split tree.
    private func paneLayoutWorkspace(
        routing: ControlRoutingSelectors,
        tabManager: TabManager
    ) -> Workspace? {
        if let workspaceID = routing.workspaceID {
            guard !AppDelegate.isWindowDockRoutingId(workspaceID) else { return nil }
            return AppDelegate.shared?.workspaceFor(tabId: workspaceID)
                ?? tabManager.tabs.first(where: { $0.id == workspaceID })
        }
        if let paneID = routing.paneID {
            if let owner = tabManager.tabs.first(where: { ws in
                ws.bonsplitController.allPaneIds.contains { $0.id == paneID }
            }) {
                return owner
            }
            if let located = v2LocatePane(paneID) { return located.workspace }
        }
        if let surfaceID = routing.surfaceID,
           let workspace = tabManager.tabs.first(where: { $0.panels[surfaceID] != nil }) {
            return workspace
        }
        guard let selectedID = tabManager.selectedTabId else { return nil }
        return tabManager.tabs.first(where: { $0.id == selectedID })
    }

    // MARK: - zoom

    func controlPaneZoom(
        routing: ControlRoutingSelectors,
        paneID: UUID?,
        surfaceID: UUID?,
        state: ControlPaneZoomState
    ) -> ControlPaneZoomResolution {
        guard let tabManager = resolveTabManager(routing: routing) else {
            return .tabManagerUnavailable
        }

        let workspace: Workspace
        let targetPane: PaneID?
        if let paneID {
            // The resolved TabManager first, then every main window.
            if let owner = tabManager.tabs.first(where: { ws in
                ws.bonsplitController.allPaneIds.contains { $0.id == paneID }
            }), let pane = owner.bonsplitController.allPaneIds.first(where: { $0.id == paneID }) {
                workspace = owner
                targetPane = pane
            } else if let located = v2LocatePane(paneID) {
                workspace = located.workspace
                targetPane = located.paneId
            } else {
                return .paneNotFound(paneID)
            }
        } else if let surfaceID {
            guard let located = AppDelegate.shared?.locateSurface(surfaceId: surfaceID),
                  let owner = located.tabManager.tabs.first(where: { $0.id == located.workspaceId }),
                  let pane = owner.paneId(forPanelId: surfaceID) else {
                return .surfaceNotFound(surfaceID)
            }
            workspace = owner
            targetPane = pane
        } else {
            guard let resolved = paneLayoutWorkspace(routing: routing, tabManager: tabManager) else {
                return .workspaceNotFound
            }
            workspace = resolved
            targetPane = resolved.bonsplitController.zoomedPaneId ?? resolved.bonsplitController.focusedPaneId
        }

        if let workspaceID = routing.workspaceID, workspaceID != workspace.id {
            return .workspaceNotFound
        }
        guard !workspace.isRemoteTmuxMirror else {
            return .unsupported(message: "Zoom is not available in a remote tmux mirror workspace")
        }
        guard let targetPane else { return .noFocusedPane }

        switch workspace.setSplitZoom(state, paneId: targetPane) {
        case .singlePane:
            return .singlePane(paneID: targetPane.id)
        case .applied(let zoomedPaneId):
            let owner = AppDelegate.shared?.tabManagerFor(tabId: workspace.id) ?? tabManager
            return .applied(
                windowID: v2ResolveWindowId(tabManager: owner),
                workspaceID: workspace.id,
                paneID: targetPane.id,
                zoomedPaneID: zoomedPaneId
            )
        }
    }

    // MARK: - set_split_ratio

    func controlPaneSetSplitRatio(
        routing: ControlRoutingSelectors,
        splitID: UUID,
        ratio: Double
    ) -> ControlPaneSplitRatioResolution {
        guard let tabManager = resolveTabManager(routing: routing) else {
            return .tabManagerUnavailable
        }
        guard let workspace = paneLayoutWorkspace(routing: routing, tabManager: tabManager) else {
            return .workspaceNotFound
        }
        guard !workspace.isRemoteTmuxMirror else {
            return .unsupported(message: "Split ratios are owned by tmux in a remote tmux mirror workspace")
        }
        let before = workspace.splitRatiosById()
        guard let previous = before[splitID],
              workspace.bonsplitController.setDividerPosition(
                CGFloat(ratio),
                forSplit: splitID,
                fromExternal: true
              ) else {
            return .splitNotFound(splitID)
        }
        workspace.didProgrammaticallyChangeSplitGeometry()
        let applied = workspace.splitRatiosById()[splitID] ?? ratio
        if abs(applied - previous) >= 0.0001 {
            workspace.publishSplitRatioChanged(splitId: splitID, ratio: applied, previousRatio: previous)
        }
        return .updated(
            windowID: v2ResolveWindowId(tabManager: tabManager),
            workspaceID: workspace.id,
            splitID: splitID,
            ratio: applied
        )
    }
}
