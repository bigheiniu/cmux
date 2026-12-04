import AppKit
import Bonsplit
import Foundation

/// One custom-sidebar drag: the sidebar it came from and the author's opaque
/// payload string (usually JSON from `.dragPayload(...)`).
struct CustomSidebarPaneDragEntry: Equatable {
    let sidebar: String
    let payload: String
}

/// Process-local capability for dragging a custom (JS) sidebar node onto a pane.
///
/// The payload stays in this registry rather than on the pasteboard. The
/// pasteboard only carries Bonsplit's opaque capability, so the terminal
/// defers to the pane drop target (it never types the payload) and a stale
/// drag can never replay an old payload.
@MainActor
final class CustomSidebarPaneDragRegistry {
    static let shared = CustomSidebarPaneDragRegistry()

    private struct Lease {
        let registration: TabDragTransferRegistration
        let registry: TabDragTransferRegistry
    }

    private var entries: [UUID: CustomSidebarPaneDragEntry] = [:]
    private var leases: [UUID: Lease] = [:]

    func register(_ entry: CustomSidebarPaneDragEntry) -> UUID {
        let id = UUID()
        entries[id] = entry
        return id
    }

    func entry(id: UUID) -> CustomSidebarPaneDragEntry? {
        entries[id]
    }

    func retainLease(
        _ registration: TabDragTransferRegistration,
        in registry: TabDragTransferRegistry,
        for id: UUID
    ) {
        leases[id] = Lease(registration: registration, registry: registry)
    }

    func discard(id: UUID) {
        if let lease = leases.removeValue(forKey: id) {
            lease.registry.end(lease.registration)
        }
        entries[id] = nil
    }
}

/// Builds the same live tab-transfer lease used by Bonsplit's native tab drags.
@MainActor
struct CustomSidebarPaneDragPayload {
    static let kind = "customSidebarPayload"
    /// Upper bound on the author's payload; larger drags are refused at start.
    /// Stays under the event bus's 8 KB per-string limit once escaped.
    static let maxPayloadBytes = 4 * 1024

    let entry: CustomSidebarPaneDragEntry
    let dragID: UUID

    /// Registers the entry; nil when the payload is empty or over the cap.
    init?(sidebar: String, payload: String, registry: CustomSidebarPaneDragRegistry? = nil) {
        guard !payload.isEmpty, payload.utf8.count <= Self.maxPayloadBytes else { return nil }
        let entry = CustomSidebarPaneDragEntry(sidebar: sidebar, payload: payload)
        self.entry = entry
        dragID = (registry ?? .shared).register(entry)
    }

    func register(with registry: TabDragTransferRegistry) -> TabDragTransferRegistration? {
        registry.register(TabDragTransfer(
            tab: Bonsplit.Tab(
                id: TabID(uuid: dragID),
                title: entry.sidebar,
                icon: "sidebar.left",
                kind: Self.kind
            ),
            // This is a synthetic source: it does not name a live Bonsplit pane.
            sourcePaneId: PaneID(id: dragID)
        ))
    }
}

/// Starts the native drag for a custom-sidebar node carried out of the sidebar.
/// Same shape as a carried-out right-sidebar mode tab
/// (`RightSidebarModeDragPayload.beginPaneDrag`).
@MainActor
enum CustomSidebarPaneDrag {
    /// The source of the drag in flight; a newer drag retires it.
    private static var current: CustomSidebarPaneDragSource?

    /// Returns false, leaving nothing registered, when there is no live
    /// capability registry, the payload is refused, or AppKit rejects it.
    @discardableResult
    static func begin(
        sidebar: String,
        payload: String,
        from sourceView: NSView,
        event: NSEvent,
        frame: NSRect,
        image: NSImage?
    ) -> Bool {
        guard frame.width > 0, frame.height > 0,
              let registry = AppDelegate.shared?.tabDragTransferRegistry,
              let drag = CustomSidebarPaneDragPayload(sidebar: sidebar, payload: payload) else { return false }
        guard let registration = drag.register(with: registry) else {
            CustomSidebarPaneDragRegistry.shared.discard(id: drag.dragID)
            return false
        }
        // A new threshold-crossing drag proves AppKit has left any earlier one.
        current?.finish()
        current = nil
        let pasteboard = NSPasteboard(name: .drag)
        pasteboard.clearContents()
        guard registration.write(to: pasteboard) else {
            registry.end(registration)
            AppDelegate.shared?.liveTabDragCapabilityResolver.invalidate()
            CustomSidebarPaneDragRegistry.shared.discard(id: drag.dragID)
            return false
        }
        CustomSidebarPaneDragRegistry.shared.retainLease(registration, in: registry, for: drag.dragID)
        let source = CustomSidebarPaneDragSource(dragID: drag.dragID, registration: registration)
        current = source
        let item = NSDraggingItem(pasteboardWriter: registration.pasteboardItem)
        item.setDraggingFrame(frame, contents: image ?? placeholderImage(size: frame.size))
        sourceView.beginDraggingSession(with: [item], event: event, source: source)
        source.bind(sourceView: sourceView)
        return true
    }

    fileprivate static func sourceFinished(_ source: CustomSidebarPaneDragSource) {
        if current === source { current = nil }
    }

    /// A translucent rounded tile used when the sidebar row could not be rendered.
    private static func placeholderImage(size: CGSize) -> NSImage {
        let size = CGSize(width: max(1, size.width), height: max(1, size.height))
        return NSImage(size: size, flipped: false) { rect in
            NSColor.controlAccentColor.withAlphaComponent(0.25).setFill()
            NSBezierPath(roundedRect: rect.insetBy(dx: 1, dy: 1), xRadius: 6, yRadius: 6).fill()
            return true
        }
    }
}

/// Retained native source whose terminal callback ends a custom-sidebar drag.
@MainActor
final class CustomSidebarPaneDragSource: NSObject, NSDraggingSource {
    private let dragID: UUID
    private let registration: TabDragTransferRegistration
    private var isFinished = false
    // AppKit's drag loop can outlive the SwiftUI view that started it.
    private var sourceView: NSView?

    init(dragID: UUID, registration: TabDragTransferRegistration) {
        self.dragID = dragID
        self.registration = registration
    }

    func bind(sourceView: NSView) {
        guard !isFinished else { return }
        self.sourceView = sourceView
    }

    func draggingSession(
        _ session: NSDraggingSession,
        sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        context == .withinApplication ? .move : []
    }

    func draggingSession(
        _ session: NSDraggingSession,
        endedAt screenPoint: NSPoint,
        operation: NSDragOperation
    ) {
        finish()
        // The drag pasteboard keeps the capability type after the session
        // ends; clear only this registration's value.
        registration.clearResidualCapability(from: session.draggingPasteboard)
    }

    /// Ends the drag: revokes the capability and forgets the payload.
    func finish() {
        guard !isFinished else { return }
        isFinished = true
        CustomSidebarPaneDragRegistry.shared.discard(id: dragID)
        sourceView = nil
        CustomSidebarPaneDrag.sourceFinished(self)
    }
}
