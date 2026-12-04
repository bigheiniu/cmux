import AppKit
import CmuxSwiftRender
import SwiftUI

/// Injected sink that runs a sidebar button's captured ``ButtonAction``.
///
/// The interpreter and renderer stay free of cmux specifics: the host app
/// supplies a dispatch that maps an interpreted button's `ActionCommand`s onto
/// the real command surface (the cmux dispatcher), and it flows to nested
/// renderers through the SwiftUI environment via ``sidebarActionDispatch``.
///
/// ```swift
/// CustomSidebarView(fileURL: url, dataContext: ctx, dispatch: SidebarActionDispatch { action in
///     // run action.commands against the app's command dispatcher
/// })
/// ```
public struct SidebarActionDispatch: Sendable {
    /// Runs the action on the main actor when a button or tap fires.
    public let run: @MainActor @Sendable (ButtonAction) -> Void

    /// Writes plain text to the system clipboard for a JS sidebar's
    /// `clipboard.write(text)`, or `nil` when the host offers no clipboard.
    ///
    /// The runtime calls it only while it is dispatching a user gesture and
    /// only with text inside its size cap; hosts just perform the write.
    public let writeClipboard: (@MainActor @Sendable (String) -> Void)?

    /// Starts a native drag out of the sidebar for a node with
    /// `.dragPayload(...)`, or `nil` when the host has no drag destinations
    /// (the out-of-process renderer), which leaves such nodes inert.
    ///
    /// Arguments are the author's payload string, the AppKit view the drag
    /// starts from, the current `.leftMouseDragged` event, the dragging frame
    /// in that view's coordinates, and a rendered image of the node if one
    /// could be made. Returns whether a drag session started.
    public let beginPayloadDrag: BeginPayloadDrag?

    public typealias BeginPayloadDrag = @MainActor @Sendable (
        _ payload: String,
        _ source: NSView,
        _ event: NSEvent,
        _ frame: NSRect,
        _ image: NSImage?
    ) -> Bool

    /// Creates a dispatch from a run closure and an optional clipboard writer.
    ///
    /// - Parameters:
    ///   - run: Runs captured button and tap actions.
    ///   - writeClipboard: Writes gesture-approved plain text to the system
    ///     clipboard. Defaults to `nil`, which makes `clipboard.write` reject
    ///     every call (hosts such as the out-of-process renderer have no
    ///     clipboard to offer).
    ///   - beginPayloadDrag: Starts a native drag for `.dragPayload` nodes.
    ///     Defaults to `nil`, which makes those nodes inert.
    public init(
        run: @escaping @MainActor @Sendable (ButtonAction) -> Void,
        writeClipboard: (@MainActor @Sendable (String) -> Void)? = nil,
        beginPayloadDrag: BeginPayloadDrag? = nil
    ) {
        self.run = run
        self.writeClipboard = writeClipboard
        self.beginPayloadDrag = beginPayloadDrag
    }

    /// A dispatch that ignores actions; the environment default.
    public static let noop = SidebarActionDispatch { _ in }
}

private struct SidebarActionDispatchKey: EnvironmentKey {
    static let defaultValue = SidebarActionDispatch.noop
}

public extension EnvironmentValues {
    /// The action sink invoked by interpreted sidebar buttons and tap gestures.
    var sidebarActionDispatch: SidebarActionDispatch {
        get { self[SidebarActionDispatchKey.self] }
        set { self[SidebarActionDispatchKey.self] = newValue }
    }
}
