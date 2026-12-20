import AppKit
import CmuxSidebarInterpreterClient
import CmuxSidebarRemoteRender
import CmuxSwiftRender
import CmuxSwiftRenderUI
import SwiftUI

/// A custom sidebar file shown as a pop-up over the key window's panes.
///
/// `sidebar.popup.show {name, width?, height?}` opens it; it closes on Escape,
/// when focus leaves it (a pick that focuses a pane does that), or on
/// `sidebar.popup.hide`. It reads the same data context as custom sidebars,
/// including `feeds`, and always uses the in-process renderer.
struct CustomSidebarPopupRequest: Equatable, Sendable {
    let name: String
    let fileURL: URL
    let size: CGSize

    static let notificationName = Notification.Name("cmux.customSidebarPopup.request")
    static let sizeRange: ClosedRange<Double> = 200...1600
    static let defaultSize = CGSize(width: 340, height: 560)

    enum ParseError: Error, Equatable {
        case missingName
        case missingFile
    }

    static func parse(
        params: [String: Any],
        fileURL lookup: (String) -> URL?
    ) -> Result<CustomSidebarPopupRequest, ParseError> {
        let name = (params["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return .failure(.missingName) }
        guard let url = lookup(name) else { return .failure(.missingFile) }
        func dimension(_ key: String, _ fallback: CGFloat) -> CGFloat {
            let raw = (params[key] as? NSNumber)?.doubleValue ?? (params[key] as? String).flatMap(Double.init)
            guard let raw else { return fallback }
            return CGFloat(min(sizeRange.upperBound, max(sizeRange.lowerBound, raw)))
        }
        return .success(CustomSidebarPopupRequest(
            name: name,
            fileURL: url,
            size: CGSize(width: dimension("width", defaultSize.width), height: dimension("height", defaultSize.height))
        ))
    }

    /// A show notification for `request`, or a hide one when it is nil.
    static func notification(for request: CustomSidebarPopupRequest?) -> Notification {
        Notification(name: notificationName, object: nil, userInfo: request.map { ["request": Box($0)] })
    }

    static func request(from notification: Notification) -> CustomSidebarPopupRequest? {
        (notification.userInfo?["request"] as? Box)?.request
    }

    private final class Box: NSObject {
        let request: CustomSidebarPopupRequest
        init(_ request: CustomSidebarPopupRequest) { self.request = request }
    }
}

/// Owns one window's pop-up panel.
@MainActor
final class CustomSidebarPopupController {
    private var panel: CustomSidebarPopupPanel?

    func show(
        _ request: CustomSidebarPopupRequest,
        over window: NSWindow,
        dataContext: @escaping (Date) -> [String: SwiftValue]
    ) {
        hide()
        let content = window.contentLayoutRect
        let width = min(request.size.width, max(200, content.width - 40))
        let height = min(request.size.height, max(200, content.height - 40))
        let frame = window.frame
        let origin = NSPoint(
            x: frame.minX + content.midX - width / 2,
            y: frame.minY + content.maxY - 48 - height
        )
        let panel = CustomSidebarPopupPanel(
            contentRect: NSRect(origin: origin, size: NSSize(width: width, height: height)),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = window.level
        panel.contentView = NSHostingView(rootView: CustomSidebarPopupView(
            fileURL: request.fileURL,
            dataContext: dataContext
        ))
        panel.onDismiss = { [weak self, weak panel] in
            guard let self, let panel, self.panel === panel else { return }
            self.hide()
        }
        window.addChildWindow(panel, ordered: .above)
        self.panel = panel
        panel.makeKeyAndOrderFront(nil)
    }

    func hide() {
        guard let panel else { return }
        self.panel = nil
        panel.onDismiss = nil
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
        panel.contentView = nil
    }
}

private final class CustomSidebarPopupPanel: NSPanel {
    var onDismiss: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onDismiss?()
    }

    override func resignKey() {
        super.resignKey()
        // Defer so a pick's own focus change finishes before the panel goes.
        DispatchQueue.main.async { [weak self] in self?.onDismiss?() }
    }
}

private struct CustomSidebarPopupView: View {
    let fileURL: URL
    let dataContext: (Date) -> [String: SwiftValue]
    @State private var unusedWorkerClient: RenderWorkerClient?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            CustomSidebarSurface(
                fileURL: fileURL,
                dataContext: dataContext(timeline.date),
                dispatch: makeCmuxSidebarActionDispatch(sidebarFileURL: fileURL),
                rendersInProcess: true,
                client: $unusedWorkerClient
            )
        }
        .padding(.vertical, 8)
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12))
        )
    }
}
