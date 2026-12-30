import UIKit

@MainActor
func checkEmojiPanel() async throws {
    let keyboard = KeyboardView(frame: CGRect(x: 0, y: 0, width: 393, height: 280))
    var commits: [String] = []
    var usage = EmojiUsage()
    keyboard.emojiUsage = { usage }
    keyboard.saveEmojiUsage = { usage = $0 }
    keyboard.session.insert = { commits.append($0) }
    keyboard.globe.isHidden = false
    keyboard.layoutIfNeeded()
    let keys = keyboard.subviews.compactMap { $0 as? UIButton }
    let smile = keys.first { $0.accessibilityLabel == "Emoji" }!
    // Offscreen processes have no UIApplication to dispatch target-action events.
    func tap(_ key: UIButton) {
        let action = key.actions(forTarget: keyboard, forControlEvent: .touchUpInside)!.first!
        _ = keyboard.perform(NSSelectorFromString(action))
    }
    func open() async throws -> (EmojiPanel, UICollectionView) {
        tap(smile)
        // Exercise emoji layout immediately, before yielding for catalog loading.
        keyboard.layoutIfNeeded()
        let panel = keyboard.subviews.compactMap { $0 as? EmojiPanel }.first!
        precondition(!panel.isHidden && panel.frame.width == keyboard.bounds.width)
        precondition(keys.filter { !$0.isHidden }.allSatisfy {
            $0 === keyboard.globe || $0.configuration?.title == "ABC" || $0.accessibilityLabel == "Delete"
        })
        let grid = panel.subviews.compactMap { $0 as? UICollectionView }.first!
        for _ in 0..<100 where grid.numberOfSections < 10 {
            try await Task.sleep(for: .milliseconds(5))
        }
        keyboard.layoutIfNeeded()
        precondition(grid.numberOfSections == 10 && grid.numberOfItems(inSection: 0) == 30)
        return (panel, grid)
    }
    let (panel, grid) = try await open()
    guard let catalog = await EmojiCatalog.bundled.value else { preconditionFailure("Missing emoji catalog") }
    let total = catalog.sections.joined().reduce(0) { $0 + $1.choices.count }
    print("Supported emoji", total)
    precondition(catalog.sections.count == 9)
    let navigation = panel.subviews.compactMap { $0 as? UIScrollView }.first { $0 !== grid }!
    let categories = navigation.subviews.compactMap { $0 as? UIButton }
    precondition(categories.count == 10)
    for (width, height) in [(393, 280), (844, 208), (320, 280)] {
        keyboard.overrideUserInterfaceStyle = width == 844 ? .dark : .light
        keyboard.frame.size = CGSize(width: width, height: height)
        keyboard.layoutIfNeeded()
        for scroll in [grid, navigation] {
            precondition(scroll.topEdgeEffect.isHidden && scroll.bottomEdgeEffect.isHidden)
            precondition(scroll.leftEdgeEffect.isHidden && scroll.rightEdgeEffect.isHidden)
        }
        for (index, button) in categories.enumerated() {
            button.sendActions(for: .touchUpInside)
            grid.layoutIfNeeded()
            precondition(grid.indexPathsForVisibleItems.contains(IndexPath(item: 0, section: index)))
            precondition(button.accessibilityTraits.contains(.selected))
            precondition(!grid.visibleCells.isEmpty && grid.visibleCells.count < 100)
        }
    }
    precondition(commits.isEmpty)
    categories[0].sendActions(for: .touchUpInside)
    grid.layoutIfNeeded()
    let thumb = IndexPath(item: EmojiCatalog.popular.firstIndex(of: "👍")!, section: 0)
    let cell = grid.cellForItem(at: thumb)!
    precondition(cell.accessibilityCustomActions?.count == 1)
    panel.showPicker(at: thumb)
    let overlay = panel.subviews.last!
    let variants = overlay.subviews.flatMap { $0.subviews }.compactMap { $0 as? UIButton }
    precondition(variants.count == 6)
    variants[3].sendActions(for: .touchUpInside)
    grid.delegate?.collectionView?(grid, didSelectItemAt: thumb)
    precondition(commits == ["👍🏽", "👍🏽"] && usage.ranked == ["👍"])
    categories[2].sendActions(for: .touchUpInside)
    let pair = IndexPath(item: catalog.sections[1].firstIndex { $0.base == "🤝" }!, section: 2)
    grid.scrollToItem(at: pair, at: .centeredHorizontally, animated: false)
    grid.layoutIfNeeded()
    panel.showPicker(at: pair)
    let tones = panel.subviews.last!.subviews.flatMap { $0.subviews }.compactMap { $0 as? UIButton }
    precondition(tones.count == 26)
    for tone in tones {
        let frame = tone.convert(tone.bounds, to: panel)
        precondition(panel.bounds.contains(frame) && frame.maxY <= grid.frame.maxY)
    }
    tones.first { $0.currentTitle == "🫱🏻‍🫲🏿" }!.sendActions(for: .touchUpInside)
    precondition(commits.last == "🫱🏻‍🫲🏿")
    tap(keys.first { $0.configuration?.title == "ABC" }!)
    keyboard.layoutIfNeeded()
    precondition(panel.superview == nil && !keyboard.bar.isHidden && !smile.isHidden)

    let (previousPanel, reopened) = try await open()
    let first = IndexPath(item: 0, section: 0)
    precondition(reopened.cellForItem(at: first)?.accessibilityLabel == "👍🏽")
    keyboard.reset()
    keyboard.layoutIfNeeded()
    keyboard.emojiUsage = { nil }
    let (_, fresh) = try await open()
    precondition(fresh.cellForItem(at: first)?.accessibilityLabel == EmojiCatalog.popular.first)
    previousPanel.collectionView(reopened, didSelectItemAt: first)
    precondition(commits.count == 3)
    fresh.delegate?.collectionView?(fresh, didSelectItemAt: first)
    precondition(commits.count == 4 && usage.ranked == ["👍", "🤝"])

    // Revisit both layouts with and without marked spelling, including rotation.
    for layout in KeyboardLayout.allCases {
        for composing in [false, true] {
            keyboard.reset()
            var profile = KeyboardProfile()
            profile.keyboardLayout = layout
            profile.ranking = false
            keyboard.apply(profile)
            if composing { keyboard.session.type("ni") }
            let spelling = keyboard.session.buffer
            let (panel, _) = try await open()
            for size in [CGSize(width: 393, height: 280), CGSize(width: 844, height: 208)] {
                keyboard.frame.size = size
                keyboard.layoutIfNeeded()
                panel.layoutIfNeeded()
                precondition(panel.composing == composing && keyboard.bar.isHidden != composing)
                precondition(keyboard.session.buffer == spelling)
            }
            tap(keys.first { $0.configuration?.title == "ABC" }!)
            keyboard.layoutIfNeeded()
            precondition(panel.superview == nil && !smile.isHidden)
            precondition(keyboard.session.buffer == spelling)
            precondition(keys.contains { !$0.isHidden && ($0.configuration?.title == "q" || $0.menu != nil) })
        }
    }
    keyboard.reset()
}
