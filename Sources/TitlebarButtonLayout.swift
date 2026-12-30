import AppKit
import Foundation
import os

/// A `titlebarButtons` entry that runs a config action (anything in `actions`).
struct TitlebarCustomButton: Hashable, Sendable {
    let actionID: String
    let title: String
    let tooltip: String?
    let icon: CmuxButtonIcon
    let iconSourcePath: String?
    /// An `image` icon, read and checked once when the config loads.
    var imageData: Data? = nil
}

/// One titlebar control. `newWorkspace` is the split "+" button (primary and
/// menu caret together).
enum TitlebarButtonItem: Hashable, Sendable {
    case toggleSidebar
    case showNotifications
    case newWorkspace
    case focusHistoryBack
    case focusHistoryForward
    case action(TitlebarCustomButton)

    static func builtIn(configID: String) -> TitlebarButtonItem? {
        switch configID {
        case "cmux.toggleSidebar", "toggleSidebar": return .toggleSidebar
        case "cmux.showNotifications", "cmux.notifications", "showNotifications": return .showNotifications
        case "cmux.newWorkspace", "newWorkspace": return .newWorkspace
        case "cmux.focusHistoryBack", "focusHistoryBack": return .focusHistoryBack
        case "cmux.focusHistoryForward", "focusHistoryForward": return .focusHistoryForward
        default: return nil
        }
    }

    fileprivate var builtInSlots: [MinimalModeSidebarControlActionSlot] {
        switch self {
        case .toggleSidebar: return [.toggleSidebar]
        case .showNotifications: return [.showNotifications]
        case .newWorkspace: return [.newTab, .newWorkspaceMenu]
        case .focusHistoryBack: return [.focusHistoryBack]
        case .focusHistoryForward: return [.focusHistoryForward]
        case .action: return []
        }
    }
}

/// The ordered titlebar row: today's built-in row unless cmux.json sets
/// `titlebarButtons`. The rendered row, its click lanes (minimal mode and the
/// drag handle) and the shortcut hints all read this one value.
struct TitlebarButtonLayout: Hashable, Sendable {
    static let maxCustomButtons = MinimalModeSidebarControlActionSlot.customActionSlots.count

    let items: [TitlebarButtonItem]

    static let standard = TitlebarButtonLayout(items: [
        .toggleSidebar, .showNotifications, .newWorkspace, .focusHistoryBack, .focusHistoryForward,
    ])

    /// Drops repeated built-ins and custom actions past ``maxCustomButtons``.
    init(items: [TitlebarButtonItem]) {
        var seen = Set<TitlebarButtonItem>()
        var customCount = 0
        var kept: [TitlebarButtonItem] = []
        for item in items {
            if case .action = item, customCount >= Self.maxCustomButtons { continue }
            guard seen.insert(item).inserted else { continue }
            if case .action = item { customCount += 1 }
            kept.append(item)
        }
        self.items = kept
    }

    /// `titlebarButtons` ids: built-ins by name, anything else by action id.
    /// Ids that name neither are skipped.
    static func resolve(
        ids: [String],
        globalConfigPath: String? = nil,
        action: (String) -> CmuxResolvedConfigAction?
    ) -> TitlebarButtonLayout {
        TitlebarButtonLayout(items: ids.compactMap { id in
            if let builtIn = TitlebarButtonItem.builtIn(configID: id) { return builtIn }
            guard let resolved = action(id) else { return nil }
            let icon = resolved.icon ?? resolved.action.defaultButtonIcon
            var imageData: Data?
            if case .imagePath = icon, let globalConfigPath,
               case .imageData(let data) = icon.bonsplitIcon(
                   configSourcePath: resolved.iconSourcePath,
                   globalConfigPath: globalConfigPath
               ) {
                imageData = data
            }
            return .action(TitlebarCustomButton(
                actionID: resolved.id,
                title: resolved.title,
                tooltip: resolved.tooltip,
                icon: icon,
                iconSourcePath: resolved.iconSourcePath,
                imageData: imageData
            ))
        })
    }

    /// Click lanes, left to right.
    var slots: [MinimalModeSidebarControlActionSlot] {
        var customIndex = 0
        return items.flatMap { item -> [MinimalModeSidebarControlActionSlot] in
            guard case .action = item else { return item.builtInSlots }
            defer { customIndex += 1 }
            return [MinimalModeSidebarControlActionSlot.customActionSlots[customIndex]]
        }
    }

    var customButtons: [TitlebarCustomButton] {
        items.compactMap { if case .action(let button) = $0 { return button } else { return nil } }
    }

    func customButton(for slot: MinimalModeSidebarControlActionSlot) -> TitlebarCustomButton? {
        guard let index = slot.customActionIndex, index < customButtons.count else { return nil }
        return customButtons[index]
    }

    func contains(_ slot: MinimalModeSidebarControlActionSlot) -> Bool {
        slots.contains(slot)
    }

    // MARK: - The app's current layout

    static let didChangeNotification = Notification.Name("cmux.titlebarButtonLayoutDidChange")

    private static let storage = OSAllocatedUnfairLock(initialState: TitlebarButtonLayout.standard)

    /// Read from geometry code on any thread; written by ``setCurrent(_:)``.
    static var current: TitlebarButtonLayout {
        storage.withLock { $0 }
    }

    /// Installs the layout the global cmux.json asks for (nil: the standard row).
    @MainActor
    static func setCurrent(_ layout: TitlebarButtonLayout?) {
        let next = layout ?? .standard
        let changed = storage.withLock { state -> Bool in
            guard state != next else { return false }
            state = next
            return true
        }
        if changed {
            NotificationCenter.default.post(name: didChangeNotification, object: nil)
        }
    }
}

@MainActor
extension AppDelegate {
    /// Runs a titlebar custom button's config action in `window`'s main window context.
    @discardableResult
    func performTitlebarCustomButton(_ slot: MinimalModeSidebarControlActionSlot, window: NSWindow?) -> Bool {
        guard let button = TitlebarButtonLayout.current.customButton(for: slot) else { return false }
        return performTitlebarCustomButton(button, window: window)
    }

    @discardableResult
    func performTitlebarCustomButton(_ button: TitlebarCustomButton, window: NSWindow?) -> Bool {
        guard let context = contextForMainWindow(window ?? NSApp.keyWindow),
              let action = context.cmuxConfigStore?.resolvedAction(id: button.actionID) else {
            return false
        }
        return executeConfiguredCmuxAction(action, context: context, preferredWindow: window)
    }
}
