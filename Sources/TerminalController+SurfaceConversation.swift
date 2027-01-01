import AppKit
import CmuxRemoteConversation
import SwiftUI

/// Container for the native conversation view over a terminal pane. It takes
/// keyboard focus so keys never reach the hidden terminal behind it.
@MainActor
final class TerminalConversationOverlayView: NSView {
    let target: TerminalConversationRequest.Target
    private var hosting: NSView?
    /// Called on every mouse-down inside the overlay: the terminal under it
    /// never sees the click, so the pane would not become the focused one.
    var onPointerDown: (@MainActor () -> Void)?
    private var mouseMonitor: Any?
    /// Drives the dimming of an inactive pane: active while the window's
    /// first responder sits inside this overlay.
    private let focus = RemoteConversationFocus()
    private var responderObservation: NSKeyValueObservation?

    init(target: TerminalConversationRequest.Target, onOpenTerminal: @escaping @MainActor () -> Void) {
        self.target = target
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        let hosting = NSHostingView(rootView: RemoteConversationView(
            target: RemoteConversationTarget(
                baseURL: target.baseURL,
                origin: target.origin,
                sessionName: target.sessionName
            ),
            focus: focus,
            onOpenTerminal: onOpenTerminal
        ))
        hosting.translatesAutoresizingMaskIntoConstraints = false
        addSubview(hosting)
        self.hosting = hosting
        NSLayoutConstraint.activate([
            hosting.leadingAnchor.constraint(equalTo: leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: trailingAnchor),
            hosting.topAnchor.constraint(equalTo: topAnchor),
            hosting.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var acceptsFirstResponder: Bool { true }

    /// SwiftUI focus (Option+Up/Down in the scroll view) needs the hosting
    /// view itself to be first responder, so focus is handed straight to it,
    /// unless a click moved it into the view (the message box) meanwhile.
    override func becomeFirstResponder() -> Bool {
        guard let hosting, let window else { return true }
        DispatchQueue.main.async { [weak self, weak window, weak hosting] in
            guard let self, let window, let hosting, hosting.window === window,
                  window.firstResponder === self else { return }
            window.makeFirstResponder(hosting)
        }
        return true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor) }
        mouseMonitor = nil
        responderObservation = nil
        guard let window else { return }
        responderObservation = window.observe(\.firstResponder, options: [.initial, .new]) { [weak self] window, _ in
            MainActor.assumeIsolated { self?.updateFocus(window.firstResponder) }
        }
        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self, let window = self.window, event.window === window, !self.isHiddenOrHasHiddenAncestor,
                      self.bounds.contains(self.convert(event.locationInWindow, from: nil)) else { return }
                self.onPointerDown?()
            }
            return event
        }
    }

    private func updateFocus(_ responder: NSResponder?) {
        let active = (responder as? NSView).map { $0 === self || $0.isDescendant(of: self) } ?? false
        if focus.isActive != active { focus.isActive = active }
    }
}

extension TerminalController {
    /// `surface.conversation.set {surface_id, state: on|off|toggle, base_url?, origin?, session?}`:
    /// shows or hides the native conversation view over a terminal pane.
    nonisolated func v2SurfaceConversationSet(params: [String: Any]) -> V2CallResult {
        let request: TerminalConversationRequest
        switch TerminalConversationRequest.parse(params) {
        case .success(let parsed): request = parsed
        case .failure(let error): return .err(code: "invalid_params", message: Self.conversationErrorMessage(error), data: nil)
        }
        return v2MainSync { () -> V2CallResult in
            guard let located = AppDelegate.shared?.workspaceContainingPanel(
                panelId: request.surfaceId,
                preferredWorkspaceId: self.v2UUID(params, "workspace_id")
            ), let panel = located.workspace.panels[request.surfaceId] as? TerminalPanel else {
                return .err(code: "not_found", message: self.controlSurfaceNotFoundMessage(), data: nil)
            }
            let hosted = panel.hostedView
            let current = hosted.conversationOverlayView as? TerminalConversationOverlayView
            let wantsOn = request.wantsConversation(currentlyOn: current != nil)
            if !wantsOn {
                hosted.setConversationOverlay(nil)
            } else {
                guard let target = request.target ?? current?.target else {
                    return .err(
                        code: "invalid_params",
                        message: Self.conversationErrorMessage(.missingTarget),
                        data: nil
                    )
                }
                if current?.target != target {
                    let overlay = TerminalConversationOverlayView(target: target) { [weak hosted] in
                        hosted?.setConversationOverlay(nil)
                    }
                    overlay.onPointerDown = { [weak hosted] in hosted?.focusPaneFromConversationPointer() }
                    hosted.setConversationOverlay(overlay)
                }
            }
            var payload: [String: Any] = [
                "surface_id": request.surfaceId.uuidString,
                "workspace_id": located.workspace.id.uuidString,
                "conversation": hosted.isConversationOverlayVisible,
            ]
            if let shown = hosted.conversationOverlayView as? TerminalConversationOverlayView {
                payload["session"] = shown.target.sessionName
            }
            return .ok(payload)
        }
    }

    private nonisolated static func conversationErrorMessage(_ error: TerminalConversationRequest.ParseError) -> String {
        switch error {
        case .missingSurface:
            return String(localized: "socket.surface.conversation.missingSurface", defaultValue: "A valid surface_id is required.")
        case .invalidState:
            return String(localized: "socket.surface.conversation.invalidState", defaultValue: "State must be on, off or toggle.")
        case .missingTarget:
            return String(
                localized: "socket.surface.conversation.missingTarget",
                defaultValue: "Turning the conversation on needs base_url, origin and session."
            )
        case .invalidBaseURL:
            return String(
                localized: "socket.surface.conversation.invalidBaseURL",
                defaultValue: "base_url must be an http(s) URL on this Mac's loopback address."
            )
        case .invalidOrigin:
            return String(localized: "socket.surface.conversation.invalidOrigin", defaultValue: "origin must be an http(s) origin.")
        case .invalidSession:
            return String(
                localized: "socket.surface.conversation.invalidSession",
                defaultValue: "session must be 1-200 characters without control characters."
            )
        }
    }
}
