import AppKit

/// Keyboard events a JS sidebar `TextField` can hand to its `onKey` handler,
/// so a search field can drive a result list without the mouse.
enum SceneTextFieldKeys {
    /// The key name for a text-editing command, or `nil` for commands the
    /// field keeps (Return, Escape, typing).
    static func key(for selector: Selector) -> String? {
        switch selector {
        case #selector(NSResponder.moveUp(_:)): return "up"
        case #selector(NSResponder.moveDown(_:)): return "down"
        case #selector(NSResponder.insertTab(_:)): return "tab"
        default: return nil
        }
    }

    /// Why an edit ended: `"return"` when the user pressed Return, `"blur"`
    /// for focus loss (a click elsewhere, Tab out).
    static func submitReason(movement: Int?) -> String {
        movement == NSTextMovement.return.rawValue ? "return" : "blur"
    }
}

/// Where the Focus Sidebar shortcut puts the keyboard in a JS sidebar.
public enum SidebarKeyboardFocus {
    /// The first visible `TextField` marked `focusTarget: true` under `view`.
    @MainActor
    public static func focusTargetField(in view: NSView?) -> NSView? {
        guard let view, !view.isHidden else { return nil }
        if let field = view as? SceneTextField, field.isFocusTarget { return field }
        for subview in view.subviews {
            if let found = focusTargetField(in: subview) { return found }
        }
        return nil
    }
}
