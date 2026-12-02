import Foundation
import Testing
@testable import SIPresentation

struct CandidateGeometryReaderTests {
    private let screen = CandidatePlacement.Screen(frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                                                   visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 875))
    private let insertion = CGRect(x: 420, y: 120, width: 0, height: 20)

    @Test func candidateWindowUsesTheInlineStartLineHeightRectangle() throws {
        let rect = try #require(CandidateGeometryReader.read(isCurrent: { true }, inlineRectangle: { offset in
            #expect(offset == 0)
            return insertion
        }))
        let anchor = try #require(CandidateAnchor(rect, screens: [screen]))
        let frame = try #require(CandidatePlacement.frame(preferredSize: CGSize(width: 480, height: 36), anchor: anchor))
        #expect(frame.minX == insertion.minX && frame.maxY == insertion.minY - 5)
        #expect(!frame.intersects(insertion))
    }

    @Test func eachUpdateResamplesTheStartEvenWhenMarkedTextHasNotChanged() throws {
        var state = MarkedTextState()
        let selection = NSRange(location: 2, length: 0)
        _ = state.shouldSend("dd", selection: selection)
        var reads = 0
        for reported in [insertion, CGRect(x: 420, y: 90, width: 0, height: 20)] {
            let rect = try #require(CandidateGeometryReader.read(isCurrent: { true }, inlineRectangle: { offset in
                #expect(offset == 0)
                reads += 1
                return reported
            }))
            state.updateCandidateStart(rect, screens: [screen])
            #expect(state.candidateStart?.rect.minY == reported.minY)
            let resent = state.shouldSend("dd", selection: selection)
            #expect(!resent)
        }
        #expect(reads == 2)
    }

    @Test func unavailableGeometryHidesAnOldAnchorAndALaterUpdateRecovers() throws {
        var state = MarkedTextState()
        _ = state.shouldSend("dd", selection: NSRange(location: 2, length: 0))
        state.updateCandidateStart(insertion, screens: [screen])
        for reported in [CGRect.zero,
                         CGRect(x: 1.6e-314, y: 1.6e-314, width: 1.6e-314, height: 6.8e-313),
                         CGRect(x: 420, y: 120, width: 1, height: -1),
                         CGRect(x: 9000, y: 9000, width: 1, height: 20)] {
            let rect = try #require(CandidateGeometryReader.read(isCurrent: { true }, inlineRectangle: { _ in reported }))
            state.updateCandidateStart(rect, screens: [screen])
            #expect(state.candidateStart == nil)
        }
        let rect = try #require(CandidateGeometryReader.read(isCurrent: { true }, inlineRectangle: { _ in insertion }))
        state.updateCandidateStart(rect, screens: [screen])
        #expect(state.candidateStart?.rect.minY == insertion.minY)
    }

    @Test func anObsoleteUpdateDoesNotQueryTheOldClient() {
        let rect = CandidateGeometryReader.read(isCurrent: { false }, inlineRectangle: { _ in
            Issue.record("An obsolete update must not read client geometry")
            return insertion
        })
        #expect(rect == nil)
    }

    @Test func cancellationOrFocusChangeDuringTheHostCallCannotRestoreAnAnchor() {
        var state = MarkedTextState()
        _ = state.shouldSend("dd", selection: NSRange(location: 2, length: 0))
        state.updateCandidateStart(insertion, screens: [screen])
        var current = true
        let rect = CandidateGeometryReader.read(isCurrent: { current }, inlineRectangle: { _ in
            current = false
            state.reset()
            return insertion
        })
        if let rect { state.updateCandidateStart(rect, screens: [screen]) }
        #expect(rect == nil && state.candidateStart == nil && state.text == nil)
    }
}
