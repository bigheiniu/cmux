import AppKit
import Foundation
import Testing

#if canImport(cmux_DEV)
@testable import cmux_DEV
#elseif canImport(cmux)
@testable import cmux
#endif

@Suite("Configurable titlebar buttons")
struct TitlebarButtonLayoutTests {
    private let config = TitlebarControlsStyle.classic.config

    private var conversation: TitlebarCustomButton {
        TitlebarCustomButton(
            actionID: "cockpit.conversationAll",
            title: "Conversation",
            tooltip: "All panes",
            icon: .symbol("text.bubble"),
            iconSourcePath: nil
        )
    }

    private var custom: TitlebarButtonLayout {
        TitlebarButtonLayout(items: [.toggleSidebar, .action(conversation)])
    }

    @Test("The standard layout keeps today's row: every built-in slot in order")
    func standardSlots() {
        #expect(TitlebarButtonLayout.standard.slots == [
            .toggleSidebar, .showNotifications, .newTab, .newWorkspaceMenu, .focusHistoryBack, .focusHistoryForward,
        ])
        #expect(TitlebarButtonLayout.standard.slots == MinimalModeSidebarControlActionSlot.allCases)
    }

    @Test("The standard layout's lanes match the fixed geometry")
    func standardGeometry() throws {
        let start = TitlebarControlsHitRegions.outerLeadingPadding + config.groupPadding.leading
        let primary = TitlebarNewWorkspaceSplitButtonMetrics.primaryWidth(config: config)
        let dropdown = TitlebarNewWorkspaceSplitButtonMetrics.dropdownWidth(config: config)
        let step = config.buttonSize + config.spacing
        let newTabX = start + 2 * step
        let backX = newTabX + primary + dropdown + config.spacing
        let expected: [ClosedRange<CGFloat>] = [
            start...(start + config.buttonSize),
            (start + step)...(start + step + config.buttonSize),
            newTabX...(newTabX + primary),
            (newTabX + primary)...(newTabX + primary + dropdown),
            backX...(backX + config.buttonSize),
            (backX + step)...(backX + step + config.buttonSize),
        ]
        #expect(TitlebarControlsHitRegions.buttonXRanges(config: config, layout: .standard) == expected)
    }

    @Test("A custom list lays out only its buttons, back to back")
    func customGeometry() throws {
        let start = TitlebarControlsHitRegions.outerLeadingPadding + config.groupPadding.leading
        let step = config.buttonSize + config.spacing
        #expect(custom.slots == [.toggleSidebar, .customAction0])
        #expect(TitlebarControlsHitRegions.buttonXRanges(config: config, layout: custom) == [
            start...(start + config.buttonSize),
            (start + step)...(start + step + config.buttonSize),
        ])
        #expect(TitlebarControlsHitRegions.buttonXRange(for: .showNotifications, config: config, layout: custom) == nil)
        #expect(TitlebarControlsHitRegions.buttonXRange(for: .focusHistoryForward, config: config, layout: custom) == nil)
        #expect(custom.customButton(for: .customAction0) == conversation)
    }

    @Test("Hidden buttons keep no click lane")
    func hiddenSlotsDoNotHit() {
        let start = TitlebarControlsHitRegions.outerLeadingPadding + config.groupPadding.leading
        let step = config.buttonSize + config.spacing
        let customCenter = NSPoint(x: start + step + config.buttonSize / 2, y: 14)
        #expect(TitlebarControlsHitRegions.sidebarActionSlot(at: customCenter, config: config, layout: custom) == .customAction0)
        let oldNewTab = NSPoint(x: start + 2 * step + 2, y: 14)
        #expect(TitlebarControlsHitRegions.sidebarActionSlot(at: oldNewTab, config: config, layout: custom) == nil)
        #expect(!TitlebarControlsHitRegions.pointFallsInButtonColumn(oldNewTab, config: config, layout: custom))
    }

    @Test("Shortcut hints only cover buttons that are shown")
    func hintSlots() {
        #expect(TitlebarShortcutHintActionSlot.visible(in: .standard) == TitlebarShortcutHintActionSlot.allCases)
        #expect(TitlebarShortcutHintActionSlot.visible(in: custom) == [.toggleSidebar])
    }

    @Test("The row width shrinks with the list")
    func rowWidth() {
        #expect(
            TitlebarControlsLayoutMetrics.buttonRowWidth(config: config, layout: custom)
                < TitlebarControlsLayoutMetrics.buttonRowWidth(config: config, layout: .standard)
        )
    }

    @Test("Config ids resolve to built-ins and actions; unknown ids are skipped")
    func resolve() {
        let action = CmuxResolvedConfigAction(
            id: "cockpit.conversationAll",
            title: "Conversation",
            subtitle: nil,
            keywords: [],
            palette: true,
            shortcut: nil,
            icon: .symbol("text.bubble"),
            tooltip: "All panes",
            action: .actionReference("x"),
            confirm: nil,
            terminalCommandTarget: nil,
            actionSourcePath: nil,
            iconSourcePath: nil
        )
        let layout = TitlebarButtonLayout.resolve(
            ids: ["cmux.toggleSidebar", "cockpit.conversationAll", "nope", "cmux.toggleSidebar"],
            action: { $0 == action.id ? action : nil }
        )
        #expect(layout == custom)
        #expect(TitlebarButtonLayout.resolve(ids: [], action: { _ in nil }).slots.isEmpty)
        let builtIns = TitlebarButtonLayout.resolve(
            ids: ["cmux.toggleSidebar", "cmux.showNotifications", "cmux.newWorkspace",
                  "cmux.focusHistoryBack", "cmux.focusHistoryForward"],
            action: { _ in nil }
        )
        #expect(builtIns == .standard)
    }

    @Test("At most four custom actions get a button")
    func customCap() {
        let items = (0..<6).map { i in
            TitlebarButtonItem.action(TitlebarCustomButton(
                actionID: "a\(i)", title: "a\(i)", tooltip: nil, icon: .symbol("star"), iconSourcePath: nil
            ))
        }
        let layout = TitlebarButtonLayout(items: items)
        #expect(layout.slots == [.customAction0, .customAction1, .customAction2, .customAction3])
    }

    @Test("cmux.json titlebarButtons parses as a list of ids")
    func parse() throws {
        let decoded = try JSONDecoder().decode(
            CmuxConfigFile.self,
            from: Data(#"{"titlebarButtons": [" cmux.toggleSidebar ", "cockpit.conversationAll", ""]}"#.utf8)
        )
        #expect(decoded.titlebarButtons == ["cmux.toggleSidebar", "cockpit.conversationAll"])
        let absent = try JSONDecoder().decode(CmuxConfigFile.self, from: Data("{}".utf8))
        #expect(absent.titlebarButtons == nil)
    }
}
