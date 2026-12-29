@testable import CmuxRemoteConversation
import Testing

@Suite struct MineNavigatorTests {
    let ids = ["a", "b", "c"]

    @Test func previousFromTheBottomGoesToTheNewest() {
        #expect(MineNavigator.previous(in: ids, from: nil) == "c")
        #expect(MineNavigator.previous(in: ids, from: "c") == "b")
        #expect(MineNavigator.previous(in: ids, from: "a") == "a")
    }

    @Test func nextPastTheNewestReturnsToTheBottom() {
        #expect(MineNavigator.next(in: ids, from: "a") == "b")
        #expect(MineNavigator.next(in: ids, from: "c") == nil)
        #expect(MineNavigator.next(in: ids, from: nil) == nil)
    }

    @Test func aCurrentIdThatScrolledAwayStartsFromTheBottom() {
        #expect(MineNavigator.previous(in: ids, from: "gone") == "c")
        #expect(MineNavigator.previous(in: [], from: nil) == nil)
    }
}
