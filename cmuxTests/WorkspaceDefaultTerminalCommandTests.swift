import Foundation
import Testing

#if canImport(cmux_DEV)
@testable import cmux_DEV
#elseif canImport(cmux)
@testable import cmux
#endif

@Suite("Workspace default terminal command")
struct WorkspaceDefaultTerminalCommandTests {
    @Test("An explicit command wins, then the remote startup, then the workspace default")
    func precedence() {
        #expect(Workspace.newTerminalStartupCommand(explicit: "htop", remote: "ssh a", workspaceDefault: "ssh b") == "htop")
        #expect(Workspace.newTerminalStartupCommand(explicit: nil, remote: "ssh a", workspaceDefault: "ssh b") == "ssh a")
        #expect(Workspace.newTerminalStartupCommand(explicit: nil, remote: nil, workspaceDefault: " ssh b ") == "ssh b")
        #expect(Workspace.newTerminalStartupCommand(explicit: nil, remote: nil, workspaceDefault: "  ") == nil)
        #expect(Workspace.newTerminalStartupCommand(explicit: nil, remote: nil, workspaceDefault: nil) == nil)
    }

    @Test("The socket method rejects a missing workspace and a non-string command", arguments: [
        [:] as [String: Any],
        ["workspace_id": "not-a-uuid", "command": "ssh devbox"],
        ["workspace_id": UUID().uuidString, "command": 42],
    ])
    func rejectsBadParams(params: [String: Any]) {
        guard case .err(let code, _, _) = TerminalController.shared.v2WorkspaceSetDefaultTerminalCommand(params: params) else {
            Issue.record("expected an error")
            return
        }
        #expect(code == "invalid_params")
    }
}
