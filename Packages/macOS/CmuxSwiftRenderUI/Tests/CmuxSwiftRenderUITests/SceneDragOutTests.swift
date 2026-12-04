import CoreGraphics
@testable import CmuxSwiftRenderUI
import Testing

/// `.dragPayload` / `onDragOut`: the prop reaches the scene node, the event
/// reaches JS, and the pure carry-out geometry.
@MainActor
struct SceneDragOutTests {
    @Test func stringPayloadRoundTripsThroughTheScene() throws {
        let runtime = SidebarJSRuntime()
        #expect(runtime.start(source: """
        sidebar(() => Text("row").dragPayload("plain"))
        """))
        #expect(runtime.errorMessage == nil)
        let root = try #require(runtime.store.rootId.flatMap { runtime.store.node($0) })
        #expect(root.props["dragPayload"] == .string("plain"))
    }

    @Test func objectPayloadIsJSONEncoded() throws {
        let runtime = SidebarJSRuntime()
        #expect(runtime.start(source: """
        sidebar(() => Text("row").dragPayload({ session: "main", n: 2 }))
        """))
        let root = try #require(runtime.store.rootId.flatMap { runtime.store.node($0) })
        #expect(root.string("dragPayload") == #"{"session":"main","n":2}"#)
    }

    @Test func reactivePayloadUpdatesAndClears() throws {
        let runtime = SidebarJSRuntime()
        #expect(runtime.start(source: """
        sidebar(() => Text("row").dragPayload(() => data.name() ? { session: data.name() } : null))
        """))
        let rootId = try #require(runtime.store.rootId)
        runtime.updateData(key: "name", value: .string("a"))
        #expect(runtime.store.node(rootId)?.string("dragPayload") == #"{"session":"a"}"#)
        runtime.updateData(key: "name", value: .string(""))
        #expect(runtime.store.node(rootId)?.props["dragPayload"] == nil)
    }

    @Test func payloadInPropsObjectIsEncodedOnReorderableRows() throws {
        let runtime = SidebarJSRuntime()
        #expect(runtime.start(source: """
        sidebar(() => Reorderable(
            { items: [{ id: "a" }, { id: "b" }], key: (w) => w.id },
            (w) => HStack({ dragPayload: { session: w().id } }, [Text(() => w().id)])
        ))
        """))
        #expect(runtime.errorMessage == nil)
        let root = try #require(runtime.store.rootId.flatMap { runtime.store.node($0) })
        let rows = root.children.compactMap { runtime.store.node($0) }
        #expect(rows.map { $0.string("dragPayload") } == [#"{"session":"a"}"#, #"{"session":"b"}"#])
    }

    @Test func dragOutEventReachesTheHandler() throws {
        let runtime = SidebarJSRuntime()
        #expect(runtime.start(source: """
        const [last, setLast] = signal("none");
        sidebar(() => VStack([
            Text("row").dragPayload("p1").onDragOut((p) => setLast(p)),
            Text(() => last()),
        ]))
        """))
        let root = try #require(runtime.store.rootId.flatMap { runtime.store.node($0) })
        let row = root.children[0]
        let label = root.children[1]
        #expect(runtime.store.node(label)?.string("text") == "none")
        runtime.dispatchEvent(nodeId: row, event: "dragOut", payload: ["payload": "p1"])
        #expect(runtime.store.node(label)?.string("text") == "p1")
    }

    @Test func dragOutDoesNotBlurTheActiveEditor() {
        #expect(!SceneEventSink.blursActiveEditor("dragOut"))
        #expect(!SceneEventSink.blursActiveEditor("dragChange"))
        #expect(!SceneEventSink.blursActiveEditor("edit"))
        #expect(SceneEventSink.blursActiveEditor("tap"))
        #expect(SceneEventSink.blursActiveEditor("move"))
    }

    @Test func onlySidewaysTravelLeavesTheColumn() {
        let width: CGFloat = 200
        #expect(!SceneDragOutMath.leavesColumn(pointerX: 0, columnWidth: width))
        #expect(!SceneDragOutMath.leavesColumn(pointerX: 120, columnWidth: width))
        #expect(!SceneDragOutMath.leavesColumn(pointerX: 200, columnWidth: width))
        #expect(SceneDragOutMath.leavesColumn(pointerX: 201, columnWidth: width))
        #expect(SceneDragOutMath.leavesColumn(pointerX: -1, columnWidth: width))
        // An unmeasured row never carries out.
        #expect(!SceneDragOutMath.leavesColumn(pointerX: 500, columnWidth: 0))
    }

    @Test func draggingFrameKeepsTheGrabPointUnderThePointer() {
        let frame = SceneDragOutMath.draggingFrame(
            location: CGPoint(x: 230, y: 18),
            grab: CGPoint(x: 30, y: 10),
            size: CGSize(width: 200, height: 24)
        )
        #expect(frame == CGRect(x: 200, y: 8, width: 200, height: 24))
    }
}
