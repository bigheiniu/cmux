import Foundation
import Testing
@testable import CmuxControlSocket

// Pane-layout defaults for fakes that do not drive zoom or split ratios. Kept
// beside its tests because `ControlCommandContextTestStubs.swift` is over its
// line budget.
extension ControlPaneContext {
    func controlPaneZoom(
        routing: ControlRoutingSelectors,
        paneID: UUID?,
        surfaceID: UUID?,
        state: ControlPaneZoomState
    ) -> ControlPaneZoomResolution { .tabManagerUnavailable }

    func controlPaneSetSplitRatio(
        routing: ControlRoutingSelectors,
        splitID: UUID,
        ratio: Double
    ) -> ControlPaneSplitRatioResolution { .tabManagerUnavailable }
}

/// Records the pane-layout seam calls and answers fixed resolutions.
@MainActor
private final class FakePaneLayoutControlCommandContext: ControlCommandContext {
    var zoomResolution: ControlPaneZoomResolution = .tabManagerUnavailable
    var zoomCalls: [(paneID: UUID?, surfaceID: UUID?, state: ControlPaneZoomState)] = []
    var ratioResolution: ControlPaneSplitRatioResolution = .tabManagerUnavailable
    var ratioCalls: [(splitID: UUID, ratio: Double)] = []
    var windows: [ControlSystemTreeWindowNode] = []

    func controlPaneRoutingResolvesTabManager(routing: ControlRoutingSelectors) -> Bool { true }

    func controlPaneZoom(
        routing: ControlRoutingSelectors,
        paneID: UUID?,
        surfaceID: UUID?,
        state: ControlPaneZoomState
    ) -> ControlPaneZoomResolution {
        zoomCalls.append((paneID, surfaceID, state))
        return zoomResolution
    }

    func controlPaneSetSplitRatio(
        routing: ControlRoutingSelectors,
        splitID: UUID,
        ratio: Double
    ) -> ControlPaneSplitRatioResolution {
        ratioCalls.append((splitID, ratio))
        if case .updated(let windowID, let workspaceID, let splitID, _) = ratioResolution {
            return .updated(windowID: windowID, workspaceID: workspaceID, splitID: splitID, ratio: ratio)
        }
        return ratioResolution
    }

    func controlSystemTreeWindows(
        requestedWindowID: UUID?,
        includeAllWindows: Bool,
        focusedWindowID: UUID?,
        workspaceFilter: UUID?
    ) -> ControlSystemTreeResolution {
        ControlSystemTreeResolution(windowFound: true, workspaceFound: true, windows: windows)
    }
}

@MainActor
@Suite("ControlCommandCoordinator pane.zoom / pane.set_split_ratio / system.tree layout ids")
struct ControlCommandCoordinatorPaneLayoutTests {
    private func run(
        _ context: FakePaneLayoutControlCommandContext,
        _ method: String,
        _ params: [String: JSONValue]
    ) throws -> ControlCallResult {
        try #require(ControlCommandCoordinator(context: context).handle(
            ControlRequest(id: .int(1), method: method, params: params)
        ))
    }

    private func errorCode(_ result: ControlCallResult) -> String? {
        if case .err(let code, _, _) = result { return code }
        return nil
    }

    // MARK: - pane.zoom

    @Test(arguments: ControlPaneZoomState.allCases)
    func zoomForwardsEachStateAndEchoesTheZoomedPane(_ state: ControlPaneZoomState) throws {
        let context = FakePaneLayoutControlCommandContext()
        let workspaceID = UUID()
        let paneID = UUID()
        let zoomed: UUID? = state == .off ? nil : paneID
        context.zoomResolution = .applied(windowID: nil, workspaceID: workspaceID, paneID: paneID, zoomedPaneID: zoomed)

        let result = try run(context, "pane.zoom", [
            "pane_id": .string(paneID.uuidString),
            "state": .string(state.rawValue.uppercased()),
        ])

        #expect(context.zoomCalls.count == 1)
        #expect(context.zoomCalls.first?.state == state)
        #expect(context.zoomCalls.first?.paneID == paneID)
        guard case .ok(.object(let payload)) = result else {
            Issue.record("expected ok, got \(result)")
            return
        }
        #expect(payload["pane_id"] == .string(paneID.uuidString))
        #expect(payload["workspace_id"] == .string(workspaceID.uuidString))
        #expect(payload["zoomed"] == .bool(zoomed != nil))
        #expect(payload["zoomed_pane_id"] == (zoomed.map { .string($0.uuidString) } ?? .null))
        #expect(payload["state"] == .string(state.rawValue))
    }

    @Test func zoomDefaultsToToggle() throws {
        let context = FakePaneLayoutControlCommandContext()
        context.zoomResolution = .noFocusedPane
        _ = try run(context, "pane.zoom", [:])
        #expect(context.zoomCalls.first?.state == .toggle)
        #expect(context.zoomCalls.first?.paneID == nil)
        #expect(context.zoomCalls.first?.surfaceID == nil)
    }

    @Test func zoomRejectsAnUnknownStateBeforeTheSeam() throws {
        let context = FakePaneLayoutControlCommandContext()
        let result = try run(context, "pane.zoom", ["state": .string("sideways")])
        #expect(errorCode(result) == "invalid_params")
        #expect(context.zoomCalls.isEmpty)
    }

    @Test func zoomRejectsMalformedPaneAndSurfaceIDs() throws {
        let context = FakePaneLayoutControlCommandContext()
        #expect(errorCode(try run(context, "pane.zoom", ["pane_id": .string("not-a-pane")])) == "invalid_params")
        #expect(errorCode(try run(context, "pane.zoom", ["surface_id": .string("nope")])) == "invalid_params")
        #expect(context.zoomCalls.isEmpty)
    }

    @Test func zoomMapsSeamFailures() throws {
        let context = FakePaneLayoutControlCommandContext()
        let paneID = UUID()
        context.zoomResolution = .paneNotFound(paneID)
        let notFound = try run(context, "pane.zoom", ["pane_id": .string(paneID.uuidString)])
        #expect(notFound == .err(code: "not_found", message: "Pane not found", data: .object(["pane_id": .string(paneID.uuidString)])))

        context.zoomResolution = .singlePane(paneID: paneID)
        #expect(errorCode(try run(context, "pane.zoom", [:])) == "invalid_state")

        context.zoomResolution = .unsupported(message: "mirror")
        #expect(try run(context, "pane.zoom", [:]) == .err(code: "invalid_state", message: "mirror", data: nil))

        let surfaceID = UUID()
        context.zoomResolution = .surfaceNotFound(surfaceID)
        #expect(errorCode(try run(context, "pane.zoom", ["surface_id": .string(surfaceID.uuidString)])) == "not_found")
        #expect(context.zoomCalls.last?.surfaceID == surfaceID)
    }

    // MARK: - pane.set_split_ratio

    @Test(arguments: [(0.5, 0.5), (0.05, 0.1), (0.95, 0.9), (-3.0, 0.1), (42.0, 0.9)])
    func setSplitRatioClampsToTheLayoutRange(_ requested: Double, _ expected: Double) throws {
        let context = FakePaneLayoutControlCommandContext()
        let splitID = UUID()
        let workspaceID = UUID()
        context.ratioResolution = .updated(windowID: nil, workspaceID: workspaceID, splitID: splitID, ratio: 0)

        let result = try run(context, "pane.set_split_ratio", [
            "workspace_id": .string(workspaceID.uuidString),
            "split_id": .string(splitID.uuidString),
            "ratio": .double(requested),
        ])

        #expect(context.ratioCalls.count == 1)
        #expect(context.ratioCalls.first?.ratio == expected)
        guard case .ok(.object(let payload)) = result else {
            Issue.record("expected ok, got \(result)")
            return
        }
        #expect(payload["split_id"] == .string(splitID.uuidString))
        #expect(payload["ratio"] == .double(expected))
        #expect(payload["requested_ratio"] == .double(requested))
    }

    @Test func setSplitRatioAcceptsIntegerAndStringNumbers() throws {
        let context = FakePaneLayoutControlCommandContext()
        context.ratioResolution = .splitNotFound(UUID())
        _ = try run(context, "pane.set_split_ratio", ["split_id": .string(UUID().uuidString), "ratio": .int(1)])
        _ = try run(context, "pane.set_split_ratio", ["split_id": .string(UUID().uuidString), "ratio": .string("0.25")])
        #expect(context.ratioCalls.map(\.ratio) == [0.9, 0.25])
    }

    @Test func setSplitRatioRejectsMissingOrInvalidParams() throws {
        let context = FakePaneLayoutControlCommandContext()
        let splitID = JSONValue.string(UUID().uuidString)
        #expect(errorCode(try run(context, "pane.set_split_ratio", ["ratio": .double(0.5)])) == "invalid_params")
        #expect(errorCode(try run(context, "pane.set_split_ratio", ["split_id": .string("x"), "ratio": .double(0.5)])) == "invalid_params")
        #expect(errorCode(try run(context, "pane.set_split_ratio", ["split_id": splitID])) == "invalid_params")
        #expect(errorCode(try run(context, "pane.set_split_ratio", ["split_id": splitID, "ratio": .bool(true)])) == "invalid_params")
        #expect(errorCode(try run(context, "pane.set_split_ratio", ["split_id": splitID, "ratio": .string("wide")])) == "invalid_params")
        #expect(errorCode(try run(context, "pane.set_split_ratio", ["split_id": splitID, "ratio": .double(.nan)])) == "invalid_params")
        #expect(context.ratioCalls.isEmpty)
    }

    @Test func setSplitRatioReportsAnUnknownSplit() throws {
        let context = FakePaneLayoutControlCommandContext()
        let splitID = UUID()
        context.ratioResolution = .splitNotFound(splitID)
        let result = try run(context, "pane.set_split_ratio", [
            "split_id": .string(splitID.uuidString),
            "ratio": .double(0.4),
        ])
        #expect(result == .err(code: "not_found", message: "Split not found", data: .object(["split_id": .string(splitID.uuidString)])))
    }

    // MARK: - system.tree

    @Test func systemTreeEmitsSplitIDsAndZoomedPane() throws {
        let context = FakePaneLayoutControlCommandContext()
        let windowID = UUID()
        let workspaceID = UUID()
        let leftPane = UUID()
        let rightPane = UUID()
        let splitID = UUID()
        let pane = { (id: UUID, index: Int) in
            ControlSystemTreePaneNode(
                paneID: id,
                index: index,
                isFocused: index == 1,
                surfaceIDs: [],
                selectedSurfaceID: nil,
                surfaces: []
            )
        }
        context.windows = [
            ControlSystemTreeWindowNode(
                summary: ControlWindowSummary(
                    windowID: windowID,
                    isKeyWindow: true,
                    isVisible: true,
                    workspaceCount: 1,
                    selectedWorkspaceID: workspaceID
                ),
                index: 0,
                workspaces: [
                    ControlSystemTreeWorkspaceNode(
                        workspaceID: workspaceID,
                        index: 0,
                        title: "Workspace",
                        description: nil,
                        isSelected: true,
                        isPinned: false,
                        panes: [pane(leftPane, 0), pane(rightPane, 1)],
                        layout: .split(
                            orientation: .horizontal,
                            ratio: 0.3,
                            first: .pane(paneID: leftPane),
                            second: .pane(paneID: rightPane),
                            splitID: splitID
                        ),
                        zoomedPaneID: rightPane
                    ),
                ]
            ),
        ]

        let result = try run(context, "system.tree", [:])
        guard case .ok(.object(let payload)) = result,
              case .array(let windows)? = payload["windows"],
              case .object(let window)? = windows.first,
              case .array(let workspaces)? = window["workspaces"],
              case .object(let workspace)? = workspaces.first,
              case .object(let layout)? = workspace["layout"] else {
            Issue.record("Unexpected system.tree result: \(result)")
            return
        }
        #expect(layout["id"] == .string(splitID.uuidString))
        #expect(layout["direction"] == .string("horizontal"))
        #expect(layout["split"] == .double(0.3))
        #expect(workspace["zoomed_pane_id"] == .string(rightPane.uuidString))
    }

    @Test func systemTreeOmitsSplitIDWhenUnknownAndEmitsNullZoom() throws {
        let context = FakePaneLayoutControlCommandContext()
        let workspaceID = UUID()
        let a = UUID()
        let b = UUID()
        context.windows = [
            ControlSystemTreeWindowNode(
                summary: ControlWindowSummary(
                    windowID: UUID(),
                    isKeyWindow: true,
                    isVisible: true,
                    workspaceCount: 1,
                    selectedWorkspaceID: workspaceID
                ),
                index: 0,
                workspaces: [
                    ControlSystemTreeWorkspaceNode(
                        workspaceID: workspaceID,
                        index: 0,
                        title: "W",
                        description: nil,
                        isSelected: true,
                        isPinned: false,
                        panes: [
                            ControlSystemTreePaneNode(paneID: a, index: 0, isFocused: true, surfaceIDs: [], selectedSurfaceID: nil, surfaces: []),
                            ControlSystemTreePaneNode(paneID: b, index: 1, isFocused: false, surfaceIDs: [], selectedSurfaceID: nil, surfaces: []),
                        ],
                        layout: .split(orientation: .vertical, ratio: 0.5, first: .pane(paneID: a), second: .pane(paneID: b))
                    ),
                ]
            ),
        ]
        let result = try run(context, "system.tree", [:])
        guard case .ok(.object(let payload)) = result,
              case .array(let windows)? = payload["windows"],
              case .object(let window)? = windows.first,
              case .array(let workspaces)? = window["workspaces"],
              case .object(let workspace)? = workspaces.first,
              case .object(let layout)? = workspace["layout"] else {
            Issue.record("Unexpected system.tree result: \(result)")
            return
        }
        #expect(layout["id"] == nil)
        #expect(workspace["zoomed_pane_id"] == .null)
    }
}
