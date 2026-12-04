import CmuxSidebarInterpreterClient
import CmuxSidebarRemoteRender
import CmuxSwiftRender
import CmuxSwiftRenderUI
import SwiftUI

/// A custom sidebar file rendered as a fixed-height strip along the bottom of
/// the window's terminal area, under every workspace.
///
/// Selected with `sidebar.statusbar.set {name, height?}`; an empty name (the
/// default) renders nothing, so the bar costs nothing until someone opts in.
/// It reads the same data context as custom sidebars, including `feeds`, and
/// always uses the in-process renderer.
struct CustomStatusBarView: View {
    @AppStorage(CustomStatusBarDefaults.sidebarNameKey) private var sidebarName = ""
    @AppStorage(CustomStatusBarDefaults.heightKey) private var height = CustomStatusBarDefaults.defaultHeight
    @State private var unusedWorkerClient: RenderWorkerClient?

    let dataContext: (Date) -> [String: SwiftValue]

    var body: some View {
        if !sidebarName.isEmpty,
           CmuxExtensionSidebarSelection.customSidebarsEnabled,
           let fileURL = CmuxExtensionSidebarSelection.customSidebarFileURL(forName: sidebarName) {
            VStack(spacing: 0) {
                Divider()
                TimelineView(.periodic(from: .now, by: 1)) { timeline in
                    CustomSidebarSurface(
                        fileURL: fileURL,
                        dataContext: dataContext(timeline.date),
                        dispatch: makeCmuxSidebarActionDispatch(),
                        rendersInProcess: true,
                        client: $unusedWorkerClient
                    )
                }
                .frame(height: min(
                    CustomStatusBarDefaults.heightRange.upperBound,
                    max(CustomStatusBarDefaults.heightRange.lowerBound, height)
                ))
                .clipped()
            }
        }
    }
}
