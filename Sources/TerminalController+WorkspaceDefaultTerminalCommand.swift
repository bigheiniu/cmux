import Foundation

/// `workspace.set_default_terminal_command {workspace_id, command?}`: the
/// command new terminals in that workspace (tab-bar "+", new tab, split)
/// start with when nothing else names one. An empty or missing `command`
/// clears it. Local socket only: the remote relay denies unknown methods and
/// command-bearing params.
extension TerminalController {
    nonisolated func v2WorkspaceSetDefaultTerminalCommand(params: [String: Any]) -> V2CallResult {
        guard let workspaceId = v2UUID(params, "workspace_id") else {
            return .err(code: "invalid_params", message: "Missing or invalid workspace_id", data: nil)
        }
        if let raw = params["command"], !(raw is String), !(raw is NSNull) {
            return .err(code: "invalid_params", message: "command must be a string", data: nil)
        }
        let command = (params["command"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = (command?.isEmpty ?? true) ? nil : command
        guard let tabManager = v2ResolveTabManager(params: params) else {
            return .err(code: "unavailable", message: "TabManager not available", data: nil)
        }
        var found = false
        v2MainSync {
            guard let workspace = tabManager.tabs.first(where: { $0.id == workspaceId }) else { return }
            workspace.defaultTerminalCommand = value
            found = true
        }
        guard found else {
            return .err(code: "not_found", message: "Workspace not found", data: ["workspace_id": workspaceId.uuidString])
        }
        return .ok(["workspace_id": workspaceId.uuidString, "command": value.map { $0 as Any } ?? NSNull()])
    }
}
