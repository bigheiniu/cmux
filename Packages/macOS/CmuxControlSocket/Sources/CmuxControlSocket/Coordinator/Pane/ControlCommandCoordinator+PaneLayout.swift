internal import Foundation

/// `pane.zoom` and `pane.set_split_ratio`: the layout verbs a controller
/// (for example a sidebar that owns a pane tree) needs to restore a zoomed
/// pane and divider ratios it recorded. Split out of `+Pane.swift` (line
/// budget).
///
/// Both run on the main actor (the default lane): they mutate the live
/// Bonsplit tree and the terminal portals, which are main-actor UI state.
extension ControlCommandCoordinator {
    /// The inclusive divider range `pane.set_split_ratio` accepts; requests
    /// outside it are clamped, matching `--layout`'s `split` handling.
    static let paneSplitRatioRange: ClosedRange<Double> = 0.1...0.9

    // MARK: - zoom

    /// `pane.zoom` — zoom, unzoom or toggle the zoom of a pane.
    ///
    /// Params: `pane_id` or `surface_id` (optional; the focused pane
    /// otherwise), `state` (`toggle` default, `on`, `off`), plus the usual
    /// routing selectors. Answers the target pane and `zoomed_pane_id` (the
    /// workspace's zoomed pane after the request, or `null`).
    func paneZoom(_ params: [String: JSONValue]) -> ControlCallResult {
        let routing = routingSelectors(params)
        let rawState = string(params, "state")?.lowercased() ?? ControlPaneZoomState.toggle.rawValue
        guard let state = ControlPaneZoomState(rawValue: rawState) else {
            return .err(
                code: "invalid_params",
                message: "state must be one of: toggle, on, off",
                data: .object(["state": .string(rawState)])
            )
        }
        let paneID = uuid(params, "pane_id")
        if hasNonNull(params, "pane_id"), paneID == nil {
            return .err(code: "invalid_params", message: "Missing or invalid pane_id", data: nil)
        }
        let surfaceID = uuid(params, "surface_id")
        if hasNonNull(params, "surface_id"), surfaceID == nil {
            return .err(code: "invalid_params", message: "Missing or invalid surface_id", data: nil)
        }
        guard context?.controlPaneRoutingResolvesTabManager(routing: routing) ?? false else {
            return .err(code: "unavailable", message: "TabManager not available", data: nil)
        }
        let resolution = context?.controlPaneZoom(
            routing: routing,
            paneID: paneID,
            surfaceID: surfaceID,
            state: state
        ) ?? .tabManagerUnavailable
        switch resolution {
        case .tabManagerUnavailable:
            return .err(code: "unavailable", message: "TabManager not available", data: nil)
        case .workspaceNotFound:
            return .err(code: "not_found", message: "Workspace not found", data: nil)
        case .paneNotFound(let id):
            return .err(code: "not_found", message: "Pane not found", data: .object(["pane_id": .string(id.uuidString)]))
        case .surfaceNotFound(let id):
            return .err(code: "not_found", message: "Surface not found", data: .object(["surface_id": .string(id.uuidString)]))
        case .noFocusedPane:
            return .err(code: "not_found", message: "No focused pane", data: nil)
        case .unsupported(let message):
            return .err(code: "invalid_state", message: message, data: nil)
        case .singlePane(let id):
            return .err(
                code: "invalid_state",
                message: "A workspace with a single pane cannot be zoomed",
                data: .object(["pane_id": .string(id.uuidString)])
            )
        case .applied(let windowID, let workspaceID, let targetPaneID, let zoomedPaneID):
            return .ok(.object([
                "window_id": orNull(windowID?.uuidString),
                "window_ref": ref(.window, windowID),
                "workspace_id": .string(workspaceID.uuidString),
                "workspace_ref": ref(.workspace, workspaceID),
                "pane_id": .string(targetPaneID.uuidString),
                "pane_ref": ref(.pane, targetPaneID),
                "state": .string(state.rawValue),
                "zoomed": .bool(zoomedPaneID != nil),
                "zoomed_pane_id": orNull(zoomedPaneID?.uuidString),
                "zoomed_pane_ref": ref(.pane, zoomedPaneID),
            ]))
        }
    }

    // MARK: - set_split_ratio

    /// `pane.set_split_ratio` — move one split's divider to a ratio.
    ///
    /// Params: `split_id` (the `id` of a `system.tree` split node), `ratio`
    /// (a number; clamped to 0.1–0.9), plus the routing selectors
    /// (`workspace_id`). Answers the split id and the applied `ratio`.
    func paneSetSplitRatio(_ params: [String: JSONValue]) -> ControlCallResult {
        let routing = routingSelectors(params)
        guard let splitID = uuid(params, "split_id") else {
            return .err(code: "invalid_params", message: "Missing or invalid split_id", data: nil)
        }
        let requestedRatio: Double?
        switch params["ratio"] {
        case .bool?, .null?, nil:
            requestedRatio = nil
        default:
            requestedRatio = double(params, "ratio")
        }
        guard let requestedRatio, requestedRatio.isFinite else {
            return .err(
                code: "invalid_params",
                message: "ratio must be a number between 0.1 and 0.9",
                data: nil
            )
        }
        let range = Self.paneSplitRatioRange
        let clamped = min(max(requestedRatio, range.lowerBound), range.upperBound)
        guard context?.controlPaneRoutingResolvesTabManager(routing: routing) ?? false else {
            return .err(code: "unavailable", message: "TabManager not available", data: nil)
        }
        let resolution = context?.controlPaneSetSplitRatio(
            routing: routing,
            splitID: splitID,
            ratio: clamped
        ) ?? .tabManagerUnavailable
        switch resolution {
        case .tabManagerUnavailable:
            return .err(code: "unavailable", message: "TabManager not available", data: nil)
        case .workspaceNotFound:
            return .err(code: "not_found", message: "Workspace not found", data: nil)
        case .splitNotFound(let id):
            return .err(code: "not_found", message: "Split not found", data: .object(["split_id": .string(id.uuidString)]))
        case .unsupported(let message):
            return .err(code: "invalid_state", message: message, data: nil)
        case .updated(let windowID, let workspaceID, let updatedSplitID, let ratio):
            return .ok(.object([
                "window_id": orNull(windowID?.uuidString),
                "window_ref": ref(.window, windowID),
                "workspace_id": .string(workspaceID.uuidString),
                "workspace_ref": ref(.workspace, workspaceID),
                "split_id": .string(updatedSplitID.uuidString),
                "ratio": .double(ratio),
                "requested_ratio": .double(requestedRatio),
            ]))
        }
    }
}
