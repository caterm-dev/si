import UIKit

/// Drives public gesture callbacks without injecting physical touches.
private final class DeleteHoldProbe: UILongPressGestureRecognizer {
    var phase = UIGestureRecognizer.State.possible
    var point = CGPoint.zero
    override var state: UIGestureRecognizer.State {
        get { phase }
        set { phase = newValue }
    }
    override func location(in view: UIView?) -> CGPoint { point }
}

/// Offscreen checks; UIKit's live button/gesture interaction still needs touch testing.
@MainActor
func checkDeleteKey() async throws {
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 280))
    let keyboard = KeyboardView(frame: window.bounds)
    window.addSubview(keyboard)
    var profile = KeyboardProfile()
    profile.displayLanguage = .english
    profile.ranking = false
    profile.nextWordSuggestions = false
    keyboard.apply(profile)
    let delete = keyboard.subviews.compactMap { $0 as? UIButton }
        .first { $0.accessibilityLabel == "Delete" }!
    let hold = delete.gestureRecognizers!.compactMap { $0 as? UILongPressGestureRecognizer }.first!
    precondition(!hold.cancelsTouchesInView && !hold.delaysTouchesBegan && !hold.delaysTouchesEnded)
    let gesture = DeleteHoldProbe()
    var erasures = 0
    keyboard.session.erase = { erasures += 1 }
    func refresh() { keyboard.layoutIfNeeded(); delete.updateConfiguration() }
    func action(_ selector: String) {
        keyboard.perform(NSSelectorFromString(selector))
        refresh()
    }
    func highlight(_ pressed: Bool) {
        // Simulate UIKit's button state separately from the long-press callback.
        delete.isHighlighted = pressed
        refresh()
    }
    func send(_ phase: UIGestureRecognizer.State, at point: CGPoint? = nil) {
        gesture.phase = phase
        gesture.point = point ?? CGPoint(x: delete.bounds.midX, y: delete.bounds.midY)
        keyboard.perform(NSSelectorFromString("holdDelete:"), with: gesture)
        refresh()
    }
    func color() -> UIColor { delete.configuration!.baseBackgroundColor! }

    for layout in [KeyboardLayout.standard, .grouped] {
        for theme in [KeyboardProfile.Theme.light, .dark] {
            profile.keyboardLayout = layout
            profile.theme = theme
            keyboard.apply(profile)
            for size in [CGSize(width: 320, height: 280), CGSize(width: 393, height: 280), CGSize(width: 740, height: 208)] {
                keyboard.frame.size = size
                keyboard.setNeedsLayout()
                refresh()
                for point in [CGPoint(x: 0.5, y: 0.5),
                              CGPoint(x: delete.bounds.midX, y: delete.bounds.midY),
                              CGPoint(x: delete.bounds.maxX - 0.5, y: delete.bounds.maxY - 0.5)] {
                    precondition(keyboard.hitTest(delete.convert(point, to: keyboard), with: nil) === delete)
                }
                let resting = color()
                let previous = erasures
                highlight(true)
                let pressed = color()
                precondition(!pressed.isEqual(resting))
                action("beginDelete")
                precondition(color().isEqual(pressed) && erasures == previous)
                highlight(false)
                action("erase")
                precondition(erasures == previous + 1 && color().isEqual(resting))
            }
        }
    }

    // A button press alone must not start any delayed deletion.
    action("beginDelete")
    let previous = erasures
    try await Task.sleep(for: .milliseconds(500))
    precondition(erasures == previous)
    action("stopRepeat")

    for layout in [KeyboardLayout.standard, .grouped] {
        profile.keyboardLayout = layout
        keyboard.apply(profile)
        refresh()
        for releaseFirst in [false, true] {
            action("beginDelete")
            highlight(true)
            let pressed = color()
            let beforeHold = erasures
            send(.began)
            precondition(erasures == beforeHold + 1 && color().isEqual(pressed))
            send(.changed)
            precondition(erasures == beforeHold + 1) // Moving inside must not restart repeat.
            for _ in 0..<100 where erasures < beforeHold + 3 {
                try await Task.sleep(for: .milliseconds(10))
            }
            refresh()
            precondition(erasures >= beforeHold + 3 && color().isEqual(pressed))
            let afterHold = erasures
            highlight(false)
            // UIKit can deliver button release and gesture end in either order.
            if releaseFirst { action("erase"); send(.ended) }
            else { send(.ended); action("erase") }
            try await Task.sleep(for: .milliseconds(120))
            precondition(erasures == afterHold)
        }
    }

    action("beginDelete")
    send(.began)
    send(.changed, at: CGPoint(x: delete.bounds.maxX + 1, y: delete.bounds.midY))
    let outside = erasures
    try await Task.sleep(for: .milliseconds(120))
    precondition(erasures == outside)
    send(.changed) // Reentry resumes the recognized hold.
    precondition(erasures == outside + 1)
    send(.cancelled)
    let cancelled = erasures
    try await Task.sleep(for: .milliseconds(120))
    precondition(erasures == cancelled)
    action("erase") // VoiceOver activation has no preceding touch-down event.
    precondition(erasures == cancelled + 1)

    action("beginDelete")
    send(.began)
    keyboard.reset()
    let reset = erasures
    try await Task.sleep(for: .milliseconds(120))
    precondition(erasures == reset && hold.isEnabled)
    action("beginDelete")
    send(.began)
    keyboard.removeFromSuperview()
    let detached = erasures
    try await Task.sleep(for: .milliseconds(120))
    precondition(erasures == detached)
    print("Delete key: native highlight, edge hit areas, separate hold/repeat, release ordering, reentry, cancellation, reset and detachment passed")
}
