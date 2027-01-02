import Testing
@testable import CmuxRemoteConversation

@Suite struct FontScaleTests {
    @Test func stepsUpAndDownThroughFixedSizes() {
        #expect(FontScale.larger(than: 1) == 1.15)
        #expect(FontScale.smaller(than: 1) == 0.85)
    }

    @Test func stopsAtTheEnds() {
        #expect(FontScale.larger(than: FontScale.steps.last!) == FontScale.steps.last!)
        #expect(FontScale.smaller(than: FontScale.steps.first!) == FontScale.steps.first!)
    }

    @Test func offStepValuesSnapToTheNextStep() {
        #expect(FontScale.larger(than: 1.05) == 1.15)
        #expect(FontScale.smaller(than: 1.05) == 1)
    }

    @Test func storedValuesAreClampedAndDefaultToOne() {
        #expect(FontScale.sanitized(0) == 1)
        #expect(FontScale.sanitized(9) == FontScale.steps.last!)
        #expect(FontScale.sanitized(0.1) == FontScale.steps.first!)
        #expect(FontScale.sanitized(1.3) == 1.3)
    }

    @Test func eachSessionKeepsItsOwnSize() {
        #expect(FontScale.defaultsKey(session: "a") != FontScale.defaultsKey(session: "b"))
    }

    @Test func scaledSizeFollowsTheScale() {
        #expect(FontScale.size(.body, scale: 1) == 13)
        #expect(FontScale.size(.body, scale: 1.5) == 19.5)
        #expect(FontScale.size(.caption, scale: 1) < FontScale.size(.callout, scale: 1))
    }
}
