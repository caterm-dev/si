import Foundation
import Testing
@testable import SIPresentation

struct CandidatePlacementTests {
    private let primary = CandidatePlacement.Screen(frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                                                    visibleFrame: CGRect(x: 0, y: 40, width: 1440, height: 835))
    private let size = CGSize(width: 300, height: 36)

    @Test func segmentationAndCaretMovementKeepTheStartWhenTheHostLineDoesNotMove() throws {
        var state = MarkedTextState()
        let start = CGRect(x: 571, y: 84, width: 1, height: 16)
        state.updateCandidateStart(start, screens: [primary])
        let originalAnchor = try #require(state.candidateStart)
        let originalFrame = try #require(CandidatePlacement.frame(preferredSize: size, anchor: originalAnchor))
        for spelling in ["xian zai wo men fenc", "xian zai wo men fen ci", "a👩‍💻bc", "אב"] {
            for caret in [spelling.utf16.count, 1, 0] {
                _ = state.shouldSend(spelling, selection: NSRange(location: caret, length: 0))
                state.updateCandidateStart(start, screens: [primary])
                let anchor = try #require(state.candidateStart)
                #expect(anchor.rect == start)
                #expect(CandidatePlacement.frame(preferredSize: size, anchor: anchor) == originalFrame)
            }
        }
    }

    @Test func hostLayoutChangesReplaceThePositionAndUnavailableGeometryClearsIt() throws {
        var state = MarkedTextState()
        _ = state.shouldSend("dd", selection: NSRange(location: 2, length: 0))
        let first = CGRect(x: 420, y: 767, width: 1, height: 30)
        let moved = CGRect(x: 420, y: 737, width: 1, height: 30)
        state.updateCandidateStart(first, screens: [primary])
        let firstAnchor = try #require(state.candidateStart)
        let firstFrame = try #require(CandidatePlacement.frame(preferredSize: size, anchor: firstAnchor))
        state.updateCandidateStart(moved, screens: [primary])
        let movedAnchor = try #require(state.candidateStart)
        let movedFrame = try #require(CandidatePlacement.frame(preferredSize: size, anchor: movedAnchor))
        #expect(movedAnchor.rect == moved)
        #expect(movedFrame.minY == firstFrame.minY - 30 && movedFrame.maxY == moved.minY - 5)
        state.updateCandidateStart(.zero, screens: [primary])
        #expect(state.candidateStart == nil)
        state.updateCandidateStart(moved, screens: [primary])
        #expect(state.candidateStart?.rect == moved)
    }

    @Test func missingStartGeometryCanRecoverWithoutKeepingAnInvalidCapture() throws {
        var state = MarkedTextState()
        _ = state.shouldSend("dd", selection: NSRange(location: 2, length: 0))
        for rect in [CGRect.zero, CGRect(x: 10, y: 20, width: 1, height: -1)] {
            state.updateCandidateStart(rect, screens: [primary])
            #expect(state.candidateStart == nil)
        }
        state.reset(preservingCandidateStart: true)
        _ = state.shouldSend("d", selection: NSRange(location: 1, length: 0))
        let start = CGRect(x: 900, y: 200, width: 1, height: 20)
        state.updateCandidateStart(start, screens: [primary])
        let anchor = try #require(state.candidateStart)
        #expect(anchor.rect == start)
        state.reset()
        #expect(state.candidateStart == nil)
    }

    @Test func losingPresentationClearsTheAnchorWithoutChangingHostMarkedText() throws {
        var state = MarkedTextState()
        let selection = NSRange(location: 2, length: 0)
        _ = state.shouldSend("ni", selection: selection)
        state.updateCandidateStart(CGRect(x: 100, y: 200, width: 1, height: 20), screens: [primary])
        state.resetCandidateStart()
        #expect(state.candidateStart == nil && state.text == "ni" && state.caretUTF16Offset == 2)
        let changed = state.shouldSend("ni", selection: selection)
        #expect(!changed)
        let newStart = CGRect(x: 300, y: 400, width: 1, height: 20)
        state.updateCandidateStart(newStart, screens: [primary])
        let anchor = try #require(state.candidateStart)
        #expect(anchor.rect == newStart)
    }

    @Test func prefixRemaindersResampleTheirOwnStartAndANewCompositionClearsIt() throws {
        var state = MarkedTextState()
        let start = CGRect(x: 370, y: 420, width: 1, height: 20)
        let nextStart = CGRect(x: 600, y: 400, width: 1, height: 20)
        state.updateCandidateStart(start, screens: [primary])
        _ = state.shouldSend("ni hao shi jie", selection: NSRange(location: 14, length: 0))

        for remainder in ["hao shi jie", "shi jie", "jie"] {
            state.reset(preservingCandidateStart: true)
            #expect(state.text == nil && state.caretUTF16Offset == nil)
            _ = state.shouldSend(remainder, selection: NSRange(location: remainder.utf16.count, length: 0))
            state.updateCandidateStart(nextStart, screens: [primary])
            #expect(state.candidateStart?.rect == nextStart)
        }

        state.reset()
        #expect(state.candidateStart == nil)
        state.updateCandidateStart(nextStart, screens: [primary])
        #expect(state.candidateStart?.rect == nextStart)
    }

    @Test func screenChangesUseTheLatestReportedStart() throws {
        var state = MarkedTextState()
        let removed = CandidatePlacement.Screen(frame: CGRect(x: 1440, y: 0, width: 1440, height: 900),
                                                visibleFrame: CGRect(x: 1440, y: 40, width: 1440, height: 835))
        let start = CGRect(x: 2000, y: 700, width: 1, height: 20)
        state.updateCandidateStart(start, screens: [primary, removed])
        state.updateCandidateStart(CGRect(x: 400, y: 650, width: 1, height: 20), screens: [primary])
        let anchor = try #require(state.candidateStart)
        #expect(anchor.rect == CGRect(x: 400, y: 650, width: 1, height: 20) && anchor.screen.frame == primary.frame)
    }

    @Test func resizingAtScreenEdgesShiftsLeftToKeepTheMinimumWidthAndFlipsWhenNeeded() throws {
        let anchor = try #require(CandidateAnchor(CGRect(x: 1430, y: 85, width: 1, height: 22), screens: [primary]))
        for size in [size, CGSize(width: 650, height: 36), CGSize(width: 650, height: 311)] {
            let frame = try #require(CandidatePlacement.frame(preferredSize: size, anchor: anchor))
            #expect(frame.minX == 960)
            if size.height == 36 { #expect(frame.maxY == 80) }
            else { #expect(frame.minY == anchor.rect.maxY + 5) }
            #expect(frame.width == 480 && frame.height == size.height)
            #expect(primary.visibleFrame.contains(frame))
        }
    }

    @Test func aDisplayNarrowerThanTheMinimumDoesNotShrinkThePanel() throws {
        let narrow = CandidatePlacement.Screen(frame: CGRect(x: 0, y: 0, width: 400, height: 900),
                                               visibleFrame: CGRect(x: 0, y: 40, width: 400, height: 835))
        let anchor = try #require(CandidateAnchor(CGRect(x: 390, y: 400, width: 1, height: 20), screens: [narrow]))
        let frame = try #require(CandidatePlacement.frame(preferredSize: size, anchor: anchor))
        #expect(frame.width == 480 && frame.minX == 0 && anchor.rect.minX == 390)
    }

    @Test func exactBottomFitStaysBelowButOnePointLessSpaceFlipsAbove() throws {
        for y in [81.0, 80.0] {
            let anchor = try #require(CandidateAnchor(CGRect(x: 100, y: y, width: 1, height: 20), screens: [primary]))
            let frame = try #require(CandidatePlacement.frame(preferredSize: size, anchor: anchor))
            #expect(frame.height == size.height)
            if y == 81 { #expect(frame.maxY == anchor.rect.minY - 5 && frame.minY == primary.visibleFrame.minY) }
            else { #expect(frame.minY == anchor.rect.maxY + 5) }
        }
    }

    @Test func neitherSideFittingClampsVerticallyWithoutShrinkingToTheSpaceBelow() throws {
        let anchor = try #require(CandidateAnchor(CGRect(x: 100, y: 400, width: 1, height: 20), screens: [primary]))
        for height in [CGFloat(700), CGFloat(1000)] {
            let frame = try #require(CandidatePlacement.frame(preferredSize: CGSize(width: 300, height: height), anchor: anchor))
            #expect(primary.visibleFrame.contains(frame))
            #expect(frame.maxY == primary.visibleFrame.maxY)
            #expect(frame.height == min(height, primary.visibleFrame.height))
            #expect(frame.minX == anchor.rect.minX)
        }
    }

    @Test func flippingUsesTheAnchorsDisplayIncludingNegativeGlobalCoordinates() throws {
        let lower = CandidatePlacement.Screen(frame: CGRect(x: -1440, y: -900, width: 1440, height: 900),
                                              visibleFrame: CGRect(x: -1440, y: -860, width: 1440, height: 835))
        let anchor = try #require(CandidateAnchor(CGRect(x: -800, y: -850, width: 1, height: 20), screens: [primary, lower]))
        let frame = try #require(CandidatePlacement.frame(preferredSize: CGSize(width: 480, height: 180), anchor: anchor))
        #expect(frame.minX == -800 && frame.minY == -825 && frame.height == 180)
        #expect(lower.visibleFrame.contains(frame))
    }

    @Test(arguments: [CGRect.zero, CGRect.null, CGRect.infinite,
                      CGRect(x: CGFloat.nan, y: 100, width: 1, height: 20),
                      CGRect(x: 100, y: 100, width: 1, height: 0),
                      CGRect(x: 1.6e-314, y: 1.6e-314, width: 1.6e-314, height: 6.8e-313),
                      CGRect(x: 100, y: 100, width: 1, height: 0.5),
                      CGRect(x: 100, y: 100, width: 1, height: -20),
                      CGRect(x: 9000, y: 9000, width: 1, height: 20)])
    func invalidInitialRectanglesAreRejected(invalid: CGRect) {
        #expect(CandidateAnchor(invalid, screens: [primary]) == nil)
    }

    @Test func zeroWidthAndGlobalOriginAreValid() throws {
        let anchor = try #require(CandidateAnchor(CGRect(x: 0, y: 0, width: 0, height: 20), screens: [primary]))
        #expect(anchor.rect.width == 1)
    }

    @Test func displaysToTheLeftAndAboveUseGlobalAppKitPoints() throws {
        let left = CandidatePlacement.Screen(frame: CGRect(x: -1920, y: 0, width: 1920, height: 1080),
                                             visibleFrame: CGRect(x: -1920, y: 0, width: 1920, height: 1055))
        let above = CandidatePlacement.Screen(frame: CGRect(x: 0, y: 900, width: 1920, height: 1080),
                                              visibleFrame: CGRect(x: 0, y: 900, width: 1920, height: 1055))
        for (rect, screen) in [(CGRect(x: -500, y: 1000, width: 1, height: 20), left),
                              (CGRect(x: 400, y: 1800, width: 1, height: 20), above)] {
            let anchor = try #require(CandidateAnchor(rect, screens: [primary, left, above]))
            #expect(anchor.screen.frame == screen.frame)
            #expect(CandidatePlacement.frame(preferredSize: size, anchor: anchor)
                    == CGRect(x: min(rect.minX, screen.visibleFrame.maxX - 480), y: rect.minY - 41, width: 480, height: 36))
        }
    }
}
