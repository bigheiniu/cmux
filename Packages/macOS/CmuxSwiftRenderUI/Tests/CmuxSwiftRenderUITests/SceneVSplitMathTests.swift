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

/// Sections with headers (`VSplit({ headers: true })`) collapse to their header
/// when dragged below `collapseBelow`, like VS Code's panes. Heights are
/// fractions of every section; 0 means collapsed; the last open section fills.
struct SceneVSplitCollapseTests {
    private let start: [Double] = [0.2, 0.3, 0.5]

    private func resized(_ s: [Double], _ index: Int, _ t: Double) -> [Double] {
        SceneVSplitMath.resizedCollapsing(s, index: index, translation: t, usable: 1000, minSection: 28, collapseBelow: 40)
    }

    private func near(_ a: [Double], _ b: [Double]) -> Bool {
        a.count == b.count && zip(a, b).allSatisfy { abs($0 - $1) < 1e-9 }
    }

    @Test func draggingTheLastDividerToTheBottomCollapsesTheLastSection() {
        #expect(near(resized(start, 1, 480), [0.2, 0.8, 0]))
    }

    @Test func draggingAboveTheThresholdOnlyResizes() {
        #expect(near(resized(start, 1, 400), [0.2, 0.7, 0.1]))
    }

    @Test func draggingTheFirstDividerToTheTopCollapsesTheFirstSection() {
        #expect(near(resized(start, 0, -170), [0, 0.5, 0.5]))
    }

    @Test func aCollapsedSectionReopensOnceDraggedPastTheThreshold() {
        let collapsed: [Double] = [0.2, 0.8, 0]
        #expect(near(resized(collapsed, 1, -30), collapsed))
        #expect(near(resized(collapsed, 1, -100), [0.2, 0.7, 0.1]))
    }

    @Test func theLastOpenSectionFills() {
        #expect(SceneVSplitMath.flexIndex([0.2, 0.3, 0.5]) == 2)
        #expect(SceneVSplitMath.flexIndex([0.2, 0.8, 0]) == 1)
        #expect(SceneVSplitMath.flexIndex([0, 0, 0]) == nil)
    }

    @Test func storedHeightsWithoutTheFillSectionGainTheRemainder() {
        #expect(near(SceneVSplitMath.allSections([0.2, 0.3], count: 3), [0.2, 0.3, 0.5]))
        #expect(near(SceneVSplitMath.allSections([0.2, 0.8, 0], count: 3), [0.2, 0.8, 0]))
    }
}
