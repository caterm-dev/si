import SICore
import UIKit

/// Exercise the shared UIKit candidate list offscreen with the packaged dictionary.
@main @MainActor
struct CandidateBarProbe {
    static func main() async throws {
        let ready = await CandidateEngine.prepareResources()
        precondition(ready)
        try await checkDeleteKey()
        _ = try await checkKeyboardLayouts()
        try await checkPunctuationKey()
        try await checkEmojiPanel()
        let keyboard = KeyboardView(frame: CGRect(x: 0, y: 0, width: 393, height: 264))
        let session = keyboard.session
        let bar = keyboard.bar
        var profile = KeyboardProfile()
        profile.ranking = false
        keyboard.apply(profile)
        var commits: [String] = []
        session.insert = { commits.append($0) }
        let list = bar.subviews.compactMap { $0 as? UICollectionView }.first!
        let expand = bar.subviews.compactMap { $0 as? UIButton }.first { $0 !== bar.learning }!

        func settle() async throws {
            for _ in 0..<500 where session.input.pendingCandidateRequest != nil {
                try await Task.sleep(for: .milliseconds(10))
            }
            precondition(session.input.pendingCandidateRequest == nil)
            keyboard.layoutIfNeeded()
        }

        func button(_ index: Int) -> UIButton {
            let path = IndexPath(item: index, section: 0)
            let cell = list.cellForItem(at: path)!
            let button = cell.contentView.subviews.compactMap { $0 as? UIButton }.first!
            precondition(button.accessibilityLabel?.isEmpty == false)
            return button
        }

        let spelling = "jintiantianqihenhao"
        for letter in spelling { session.type(String(letter)) }
        try await settle()
        let count = session.rows.count
        precondition(count > 100 && session.rows.last?.isLiteral == true)
        precondition(list.numberOfItems(inSection: 0) == count)
        let first = button(0)
        precondition(first.currentTitle == session.rows.first?.text)
        session.move(by: -1)
        keyboard.layoutIfNeeded()
        precondition(button(0) === first)
        session.move(by: 1)

        for grid in [false, true] {
            if grid { expand.sendActions(for: .touchUpInside) }
            keyboard.layoutIfNeeded()
            precondition(bar.expanded == grid && list.contentOffset == .zero)
            let visible = list.visibleCells.count
            precondition(visible > 0 && visible < count / 2)
            let last = IndexPath(item: count - 1, section: 0)
            list.scrollToItem(at: last, at: grid ? .bottom : .right, animated: false)
            list.layoutIfNeeded()
            precondition(button(count - 1).currentTitle == spelling && commits.isEmpty)
            print("Candidates", count, "visible", visible, "expanded", grid)
        }
        button(count - 1).sendActions(for: .touchUpInside)
        try await settle()
        precondition(commits == [spelling] && !bar.expanded)

        session.type("nihao")
        try await settle()
        let previous = button(0)
        session.type("ma")
        keyboard.layoutIfNeeded()
        precondition(!list.isUserInteractionEnabled && list.accessibilityElementsHidden)
        previous.sendActions(for: .touchUpInside)
        precondition(commits == [spelling])
        try await settle()
        precondition(list.isUserInteractionEnabled && !list.accessibilityElementsHidden)
        precondition(list.contentOffset == .zero)
        let expected = session.rows[0].text
        button(0).sendActions(for: .touchUpInside)
        precondition(commits == [spelling, expected])
    }
}
