#if DEBUG
/// Allow menu dismissal to settle before fixing the export's focus boundary.
struct AXExportFocusState<Element> {
    enum Decision: Equatable { case waiting, ready, changed, unstable }

    private let equal: (Element, Element) -> Bool
    private var previous: (window: Element?, control: Element?)?
    private var observations = 0
    private var consecutiveMatches = 0
    private var isReady = false

    init(equal: @escaping (Element, Element) -> Bool) {
        self.equal = equal
    }

    mutating func observe(window: Element?, control: Element?) -> Decision {
        let matches = previous.map { same($0.window, window) && same($0.control, control) } ?? false
        // Once traversal starts, never adopt a different focus or retry the capture.
        if isReady { return matches ? .ready : .changed }
        observations += 1
        consecutiveMatches = matches ? consecutiveMatches + 1 : 1
        previous = (window, control)
        if consecutiveMatches >= 3 {
            isReady = true
            return .ready
        }
        return observations >= 10 ? .unstable : .waiting
    }

    private func same(_ lhs: Element?, _ rhs: Element?) -> Bool {
        switch (lhs, rhs) {
        case (nil, nil): true
        case let (lhs?, rhs?): equal(lhs, rhs)
        default: false
        }
    }
}
#endif
