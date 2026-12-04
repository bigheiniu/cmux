public import Foundation

/// The zoom transition `pane.zoom` asks for (`state` param).
public enum ControlPaneZoomState: String, Sendable, Equatable, CaseIterable {
    /// Zoom the target pane, or unzoom it when it is already the zoomed pane.
    case toggle
    /// Make the target pane the zoomed pane (a no-op when it already is).
    case on
    /// Clear any zoom in the target workspace (a no-op when nothing is zoomed).
    case off
}

/// The outcome of `pane.zoom`.
///
/// The coordinator validates the `state`, `pane_id` and `surface_id` params;
/// the seam resolves the workspace and pane, applies the zoom through the same
/// `Workspace` path the tab context menu and the zoom shortcut use, and returns
/// this resolution.
public enum ControlPaneZoomResolution: Sendable, Equatable {
    /// No TabManager resolved (`unavailable`).
    case tabManagerUnavailable
    /// A TabManager resolved but no workspace did (`not_found`).
    case workspaceNotFound
    /// The explicit `pane_id` is not a pane of a main-area workspace
    /// (`not_found`, `data: {"pane_id": …}`).
    case paneNotFound(UUID)
    /// The explicit `surface_id` is not a surface of a main-area workspace
    /// (`not_found`, `data: {"surface_id": …}`).
    case surfaceNotFound(UUID)
    /// No pane was named and the workspace has no focused pane (`not_found`).
    case noFocusedPane
    /// The workspace's layout is owned elsewhere (a remote tmux mirror), so
    /// cmux cannot zoom it (`invalid_state`).
    case unsupported(message: String)
    /// A zoom was requested in a workspace with a single pane, which cannot be
    /// zoomed (`invalid_state`, `data: {"pane_id": …}`).
    case singlePane(paneID: UUID)
    /// The request was applied (or was already satisfied). Carries the target
    /// pane and the workspace's zoomed pane after the request, `nil` when no
    /// pane is zoomed.
    case applied(windowID: UUID?, workspaceID: UUID, paneID: UUID, zoomedPaneID: UUID?)
}
