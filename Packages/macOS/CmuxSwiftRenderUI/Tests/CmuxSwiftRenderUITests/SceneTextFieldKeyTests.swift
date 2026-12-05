import AppKit
import Testing
@testable import CmuxSwiftRenderUI

@MainActor
@Suite("Sidebar text field keys")
struct SceneTextFieldKeyTests {
    @Test func arrowAndTabSelectorsMapToKeyNames() {
        #expect(SceneTextFieldKeys.key(for: #selector(NSResponder.moveUp(_:))) == "up")
        #expect(SceneTextFieldKeys.key(for: #selector(NSResponder.moveDown(_:))) == "down")
        #expect(SceneTextFieldKeys.key(for: #selector(NSResponder.insertTab(_:))) == "tab")
        #expect(SceneTextFieldKeys.key(for: #selector(NSResponder.insertNewline(_:))) == nil)
        #expect(SceneTextFieldKeys.key(for: #selector(NSResponder.cancelOperation(_:))) == nil)
    }

    @Test func submitSaysWhetherReturnEndedTheEdit() {
        #expect(SceneTextFieldKeys.submitReason(movement: NSTextMovement.return.rawValue) == "return")
        #expect(SceneTextFieldKeys.submitReason(movement: NSTextMovement.other.rawValue) == "blur")
        #expect(SceneTextFieldKeys.submitReason(movement: nil) == "blur")
    }

    @Test func keyEventsDoNotBlurTheField() {
        #expect(!SceneEventSink.blursActiveEditor("key"))
    }

    @Test func keysReachOnKeyAndSubmitCarriesItsReason() throws {
        let runtime = SidebarJSRuntime()
        #expect(runtime.start(source: """
        const [last, setLast] = signal("none");
        sidebar(() => VStack([
            TextField("", { focusTarget: true, onKey: (k) => setLast("key:" + k),
                            onSubmit: (t, info) => setLast("submit:" + t + ":" + info.reason) }),
            Text(() => last()),
        ]))
        """))
        #expect(runtime.errorMessage == nil)
        let root = try #require(runtime.store.rootId.flatMap { runtime.store.node($0) })
        let field = root.children[0]
        let label = root.children[1]
        #expect(runtime.store.node(field)?.bool("focusTarget") == true)
        #expect(runtime.store.node(field)?.bool("handlesKeys") == true)
        runtime.dispatchEvent(nodeId: field, event: "key", payload: ["key": "down"])
        #expect(runtime.store.node(label)?.string("text") == "key:down")
        runtime.dispatchEvent(nodeId: field, event: "submit", payload: ["text": "swe", "reason": "return"])
        #expect(runtime.store.node(label)?.string("text") == "submit:swe:return")
    }

    @Test func fieldsWithoutOnKeyLeaveArrowsToAppKit() throws {
        let runtime = SidebarJSRuntime()
        #expect(runtime.start(source: #"sidebar(() => TextField("", {}))"#))
        let root = try #require(runtime.store.rootId.flatMap { runtime.store.node($0) })
        #expect(root.bool("handlesKeys") == false)
        #expect(root.bool("focusTarget") == false)
    }
}
