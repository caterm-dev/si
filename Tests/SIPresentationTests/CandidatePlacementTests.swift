import Foundation
import Testing
@testable import SIPresentation

struct CandidatePlacementTests {
    private let primary = CandidatePlacement.Screen(frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                                                    visibleFrame: CGRect(x: 0, y: 40, width: 1440, height: 835))
    private let size = CGSize(width: 300, height: 36)

    @Test func segmentationEditsWrappingAndCaretMovementKeepTheCompositionStart() throws {
        var state = MarkedTextState()
        let start = CGRect(x: 571, y: 84, width: 1, height: 16)
        _ = state.shouldSend("x", selection: NSRange(location: 1, length: 0))
        state.captureCandidateStart(start, screens: [primary])
        let initialAnchor = try #require(state.candidateStart)
        let originalFrame = try #require(CandidatePlacement.frame(preferredSize: size, anchor: initialAnchor))
        let laterRectangles = [CGRect(x: 694, y: 84, width: 1, height: 16),
                               CGRect(x: 100, y: 64, width: 1, height: 16),
                               CGRect(x: 587, y: 90, width: 1, height: 16), .zero]
        for spelling in ["xian zai wo men fenc", "xian zai wo men fen ci", "xian zai wo men fenc",
                         "xian zai wo men fen ci a", "a👩‍💻bc", "אב"] {
            for caret in [spelling.utf16.count, 1, 0] {
                _ = state.shouldSend(spelling, selection: NSRange(location: caret, length: 0))
                for reported in laterRectangles {
                    state.captureCandidateStart(reported, screens: [primary])
                    let anchor = try #require(state.candidateStart)
                    #expect(anchor.rect == start)
                    #expect(CandidatePlacement.frame(preferredSize: size, anchor: anchor) == originalFrame)
                }
            }
        }
    }

    @Test func missingStartGeometryCanRecoverWithoutKeepingAnInvalidCapture() throws {
        var state = MarkedTextState()
        _ = state.shouldSend("dd", selection: NSRange(location: 2, length: 0))
        for rect in [CGRect.zero, CGRect(x: 10, y: 20, width: 1, height: -1)] {
            state.captureCandidateStart(rect, screens: [primary])
            #expect(state.candidateStart == nil)
        }
        state.reset(preservingCandidateStart: true)
        _ = state.shouldSend("d", selection: NSRange(location: 1, length: 0))
        let start = CGRect(x: 900, y: 200, width: 1, height: 20)
        state.captureCandidateStart(start, screens: [primary])
        let anchor = try #require(state.candidateStart)
        #expect(anchor.rect == start)
        state.reset()
        #expect(state.candidateStart == nil)
    }

    @Test func losingPresentationClearsTheAnchorWithoutChangingHostMarkedText() throws {
        var state = MarkedTextState()
        let selection = NSRange(location: 2, length: 0)
        _ = state.shouldSend("ni", selection: selection)
        state.captureCandidateStart(CGRect(x: 100, y: 200, width: 1, height: 20), screens: [primary])
        state.resetCandidateStart()
        #expect(state.candidateStart == nil && state.text == "ni" && state.caretUTF16Offset == 2)
        let changed = state.shouldSend("ni", selection: selection)
        #expect(!changed)
        let newStart = CGRect(x: 300, y: 400, width: 1, height: 20)
        state.captureCandidateStart(newStart, screens: [primary])
        let anchor = try #require(state.candidateStart)
        #expect(anchor.rect == newStart)
    }

    @Test func documentGeometryUsesExactValidatedUTF16Positions() throws {
        let marked = NSRange(location: 2699, length: 8)
        let range = try #require(CandidateAnchor.documentRange(inlineOffset: 6, inlineUTF16Count: 8, marked: marked))
        #expect(range == NSRange(location: 2705, length: 0))
        #expect(CandidateAnchor.acceptsDocumentGeometry(actual: range, requested: range, marked: marked))
        #expect(!CandidateAnchor.acceptsDocumentGeometry(actual: marked, requested: range, marked: marked))
        #expect(!CandidateAnchor.acceptsDocumentGeometry(actual: NSRange(location: 2705, length: 3),
                                                        requested: range, marked: marked))
        #expect(CandidateAnchor.documentRange(inlineOffset: 6, inlineUTF16Count: 7, marked: marked) == nil)
        #expect(CandidateAnchor.documentRange(inlineOffset: 9, inlineUTF16Count: 8, marked: marked) == nil)
        #expect(CandidateAnchor.documentRange(inlineOffset: 1, inlineUTF16Count: 8,
                                             marked: NSRange(location: Int.max - 1, length: 8)) == nil)
    }

    @Test func prefixRemaindersKeepTheStartAndANewCompositionCapturesANewStart() throws {
        var state = MarkedTextState()
        let start = CGRect(x: 370, y: 420, width: 1, height: 20)
        let nextStart = CGRect(x: 600, y: 400, width: 1, height: 20)
        state.captureCandidateStart(start, screens: [primary])
        _ = state.shouldSend("ni hao shi jie", selection: NSRange(location: 14, length: 0))

        for remainder in ["hao shi jie", "shi jie", "jie"] {
            state.reset(preservingCandidateStart: true)
            #expect(state.text == nil && state.caretUTF16Offset == nil)
            _ = state.shouldSend(remainder, selection: NSRange(location: remainder.utf16.count, length: 0))
            state.captureCandidateStart(nextStart, screens: [primary])
            #expect(state.candidateStart?.rect == start)
        }

        state.reset()
        #expect(state.candidateStart == nil)
        state.captureCandidateStart(nextStart, screens: [primary])
        #expect(state.candidateStart?.rect == nextStart)
    }

    @Test func screenChangesDoNotRecalculateTheCapturedStart() throws {
        var state = MarkedTextState()
        let removed = CandidatePlacement.Screen(frame: CGRect(x: 1440, y: 0, width: 1440, height: 900),
                                                visibleFrame: CGRect(x: 1440, y: 40, width: 1440, height: 835))
        let start = CGRect(x: 2000, y: 700, width: 1, height: 20)
        state.captureCandidateStart(start, screens: [primary, removed])
        state.captureCandidateStart(CGRect(x: 400, y: 650, width: 1, height: 20), screens: [primary])
        let anchor = try #require(state.candidateStart)
        #expect(anchor.rect == start && anchor.screen.frame == removed.frame)
    }

    @Test func resizingAtScreenEdgesShiftsLeftToKeepTheMinimumWidthAndFlipsWhenNeeded() throws {
        let anchor = try #require(CandidateAnchor(CGRect(x: 1430, y: 80, width: 1, height: 22), screens: [primary]))
        for size in [size, CGSize(width: 650, height: 36), CGSize(width: 650, height: 311)] {
            let frame = try #require(CandidatePlacement.frame(preferredSize: size, anchor: anchor))
            #expect(frame.minX == 960)
            if size.height == 36 { #expect(frame.maxY == 80) }
            else { #expect(frame.minY == anchor.rect.maxY) }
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
        for y in [76.0, 75.0] {
            let anchor = try #require(CandidateAnchor(CGRect(x: 100, y: y, width: 1, height: 20), screens: [primary]))
            let frame = try #require(CandidatePlacement.frame(preferredSize: size, anchor: anchor))
            #expect(frame.height == size.height)
            if y == 76 { #expect(frame.maxY == anchor.rect.minY && frame.minY == primary.visibleFrame.minY) }
            else { #expect(frame.minY == anchor.rect.maxY) }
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
        #expect(frame.minX == -800 && frame.minY == -830 && frame.height == 180)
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
                    == CGRect(x: min(rect.minX, screen.visibleFrame.maxX - 480), y: rect.minY - 36, width: 480, height: 36))
        }
    }
}
