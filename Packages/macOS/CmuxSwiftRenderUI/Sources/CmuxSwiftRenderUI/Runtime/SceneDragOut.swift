import AppKit
import SwiftUI

extension SceneEventSink {
    /// Event names that leave an active inline editor alone. Every other event
    /// is a click elsewhere in the sidebar and blur-commits the editor.
    ///
    /// The field's own `submit`/`cancel`/`edit` must not re-blur (`edit` fires
    /// on every keystroke of a live search field). Drag feedback and drag-out
    /// are informational: a drag leaving the sidebar is not a click in it.
    static let nonBlurringEvents: Set<String> = ["submit", "cancel", "edit", "key", "dragChange", "dragOut"]

    static func blursActiveEditor(_ event: String) -> Bool {
        !nonBlurringEvents.contains(event)
    }
}

/// Pure geometry for carrying a row out of a `Reorderable` column.
enum SceneDragOutMath {
    /// Whether the pointer, in the row's local coordinates, has left the
    /// column sideways. Vertical travel never leaves: dragging up or down
    /// past the list ends stays an in-list reorder.
    static func leavesColumn(pointerX: CGFloat, columnWidth: CGFloat) -> Bool {
        guard columnWidth > 0 else { return false }
        return pointerX < 0 || pointerX > columnWidth
    }

    /// The dragging frame, in the node's local (flipped) coordinates, that
    /// keeps the grab point under the pointer.
    static func draggingFrame(location: CGPoint, grab: CGPoint, size: CGSize) -> CGRect {
        CGRect(x: location.x - grab.x, y: location.y - grab.y, width: size.width, height: size.height)
    }
}

/// The AppKit views native drags start from, one per node or row.
@MainActor
final class SceneDragAnchors {
    private final class Weak {
        weak var view: NSView?
    }

    private var views: [String: Weak] = [:]

    func view(for id: String) -> NSView? {
        views[id]?.view
    }

    func set(_ view: NSView, for id: String) {
        let box = views[id] ?? Weak()
        box.view = view
        views[id] = box
    }
}

/// A hit-test-transparent, flipped view behind a node, so its coordinates
/// match the node's SwiftUI local space.
struct SceneDragAnchorView: NSViewRepresentable {
    let anchors: SceneDragAnchors
    let id: String

    func makeNSView(context: Context) -> NSView {
        let view = AnchorView()
        anchors.set(view, for: id)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        anchors.set(nsView, for: id)
    }

    private final class AnchorView: NSView {
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

/// Starts the host's native drag for a node and reports `dragOut` to JS.
@MainActor
enum SceneDragOutStarter {
    static func start(
        node: SceneNode,
        payload: String,
        anchor: NSView?,
        location: CGPoint,
        grab: CGPoint,
        size: CGSize,
        store: SceneStore?,
        dispatch: SidebarActionDispatch,
        sink: SceneEventSink
    ) -> Bool {
        guard let begin = dispatch.beginPayloadDrag,
              let anchor,
              size.width > 0, size.height > 0,
              let event = NSApp.currentEvent, event.type == .leftMouseDragged else { return false }
        let frame = SceneDragOutMath.draggingFrame(location: location, grab: grab, size: size)
        let image = dragImage(nodeId: node.id, store: store, size: size, scale: anchor.window?.backingScaleFactor ?? 2)
        guard begin(payload, anchor, event, frame, image) else { return false }
        sink.send(node.id, "dragOut", ["payload": payload])
        return true
    }

    /// Renders the node as it looks at rest. Nil when SwiftUI cannot render it
    /// (the host then draws a placeholder).
    private static func dragImage(nodeId: String, store: SceneStore?, size: CGSize, scale: CGFloat) -> NSImage? {
        guard let store else { return nil }
        let renderer = ImageRenderer(
            content: SceneNodeView(nodeId: nodeId)
                .environment(\.sceneStore, store)
                .frame(width: size.width, height: size.height, alignment: .topLeading)
        )
        renderer.scale = scale
        return renderer.nsImage
    }
}

/// `.dragPayload(...)` on a node outside a `Reorderable`: dragging it more than
/// a few points starts a native drag the host routes to pane drop targets. A
/// plain click still taps (the drag never begins under its threshold).
struct SceneDragOut: ViewModifier {
    let node: SceneNode
    @Environment(\.sidebarActionDispatch) private var dispatch
    @Environment(\.sceneStore) private var store
    @Environment(\.sceneEventSink) private var sink
    @State private var anchors = SceneDragAnchors()
    @State private var size: CGSize = .zero
    /// The gesture that already started a drag; AppKit owns it from there.
    @State private var startedAt: CGPoint?

    func body(content: Content) -> some View {
        if let payload = node.string("dragPayload"), !payload.isEmpty, dispatch.beginPayloadDrag != nil {
            content
                .background(SceneDragAnchorView(anchors: anchors, id: node.id))
                .onGeometryChange(for: CGSize.self, of: { $0.size }) { size = $0 }
                .gesture(
                    DragGesture(minimumDistance: 4)
                        .onChanged { value in
                            guard startedAt != value.startLocation else { return }
                            startedAt = value.startLocation
                            _ = SceneDragOutStarter.start(
                                node: node, payload: payload,
                                anchor: anchors.view(for: node.id),
                                location: value.location, grab: value.startLocation,
                                size: size, store: store, dispatch: dispatch, sink: sink
                            )
                        }
                        .onEnded { _ in startedAt = nil }
                )
        } else {
            content
        }
    }
}
