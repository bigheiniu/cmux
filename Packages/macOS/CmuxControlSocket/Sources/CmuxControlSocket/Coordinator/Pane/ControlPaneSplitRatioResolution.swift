public import Foundation

/// The outcome of `pane.set_split_ratio`.
///
/// The coordinator validates `split_id` and `ratio` and clamps the ratio to
/// 0.1–0.9; the seam resolves the workspace, finds the split by its Bonsplit
/// id (the `id` that `system.tree` emits on split nodes), moves the divider,
/// and returns this resolution.
public enum ControlPaneSplitRatioResolution: Sendable, Equatable {
    /// No TabManager resolved (`unavailable`).
    case tabManagerUnavailable
    /// A TabManager resolved but no workspace did (`not_found`).
    case workspaceNotFound
    /// The workspace has no split with this id (`not_found`,
    /// `data: {"split_id": …}`).
    case splitNotFound(UUID)
    /// The workspace's layout is owned elsewhere (a remote tmux mirror), so
    /// cmux cannot move its dividers (`invalid_state`).
    case unsupported(message: String)
    /// The divider moved. `ratio` is the divider position read back after the
    /// move (Bonsplit may clamp further to its configured range).
    case updated(windowID: UUID?, workspaceID: UUID, splitID: UUID, ratio: Double)
}
