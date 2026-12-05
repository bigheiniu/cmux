@testable import CmuxSwiftRenderUI
import Testing

struct SceneVSplitMathTests {
    // Two sized sections (0.2, 0.3) above a fill section (0.5) in 1000pt.
    private let start: [Double] = [0.2, 0.3]

    @Test func draggingTheFirstDividerMovesHeightBetweenItsNeighbours() {
        let next = SceneVSplitMath.resized(start, index: 0, translation: 100, usable: 1000, minSection: 28)
        #expect(abs(next[0] - 0.3) < 1e-9)
        #expect(abs(next[1] - 0.2) < 1e-9)
    }

    @Test func theLastDividerTakesFromTheFillSection() {
        let next = SceneVSplitMath.resized(start, index: 1, translation: 100, usable: 1000, minSection: 28)
        #expect(abs(next[0] - 0.2) < 1e-9)
        #expect(abs(next[1] - 0.4) < 1e-9)
    }

    @Test func aSectionNeverShrinksBelowTheMinimum() {
        let up = SceneVSplitMath.resized(start, index: 0, translation: -900, usable: 1000, minSection: 28)
        #expect(abs(up[0] - 0.028) < 1e-9)
        let down = SceneVSplitMath.resized(start, index: 0, translation: 900, usable: 1000, minSection: 28)
        #expect(abs(down[1] - 0.028) < 1e-9)
    }

    @Test func theSameTranslationAlwaysGivesTheSameHeights() {
        // The result depends only on where the drag started and how far the
        // pointer moved, so holding the pointer still cannot oscillate.
        let a = SceneVSplitMath.resized(start, index: 0, translation: 40, usable: 1000, minSection: 28)
        let b = SceneVSplitMath.resized(start, index: 0, translation: 40, usable: 1000, minSection: 28)
        #expect(a == b)
    }
}
