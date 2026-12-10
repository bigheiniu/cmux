import Foundation
import Testing

#if canImport(cmux_DEV)
@testable import cmux_DEV
#elseif canImport(cmux)
@testable import cmux
#endif

@Suite("Surface tab bar toggle pane zoom button")
struct SurfaceTabBarTogglePaneZoomTests {
    @Test("Config ids resolve to the toggle pane zoom built-in", arguments: [
        "cmux.togglePaneZoom", "togglePaneZoom", "cmux.toggleZoom", "toggleZoom",
    ])
    func resolvesConfigIDs(id: String) {
        #expect(CmuxSurfaceTabBarBuiltInAction(configID: id) == .togglePaneZoom)
    }

    @Test("It is a custom action bound to the pane zoom shortcut, not a copy")
    @MainActor
    func metadata() {
        let action = CmuxSurfaceTabBarBuiltInAction.togglePaneZoom
        #expect(action.configID == "cmux.togglePaneZoom")
        #expect(action.defaultIcon == "arrow.up.left.and.arrow.down.right")
        #expect(action.bonsplitAction == nil)
        #expect(action.shortcutAction == .toggleSplitZoom)
        #expect(action.terminalCopyAction == nil)
        #expect(Workspace.surfaceTabBarBuiltInActionIsAvailable(action))
    }
}
