import AppKit

/// Session-local gesture state. It records key identities, never typed text.
struct ModifierTap {
    static let maximumDuration: TimeInterval = 0.3
    private let receivesOrdinaryKeyUps: Bool
    private var pressedKeys: Set<UInt16> = []
    private var previousModifiers: NSEvent.ModifierFlags = []
    private var pending: (keyCode: UInt16, timestamp: TimeInterval)?
    private var shortcutGeneration: UInt64?

    // AppKit's recorder receives ordinary key-ups; IMK hosts need not deliver them.
    // Only retain held-key identities when that event stream is complete.
    init(receivesOrdinaryKeyUps: Bool = false) {
        self.receivesOrdinaryKeyUps = receivesOrdinaryKeyUps
    }

    mutating func cancel() { pending = nil }

    mutating func handle(type: NSEvent.EventType, keyCode: UInt16, modifiers: NSEvent.ModifierFlags,
                         timestamp: TimeInterval, shortcut: DirectInputShortcut, mouseButtons: Int = 0,
                         shortcutGeneration: UInt64 = 0) -> Bool {
        if self.shortcutGeneration != shortcutGeneration {
            cancel()
            self.shortcutGeneration = shortcutGeneration
        }
        let flags = modifiers.intersection(DirectInputShortcut.relevantModifiers)
        defer { previousModifiers = flags }
        switch type {
        case .keyDown:
            if receivesOrdinaryKeyUps, keyCode < 128 { pressedKeys.insert(keyCode) }
            cancel()
        case .keyUp:
            pressedKeys.remove(keyCode)
            cancel()
        case .flagsChanged:
            guard let expected = shortcut.singleModifier, mouseButtons == 0,
                  pressedKeys.isEmpty, timestamp.isFinite else { cancel(); return false }
            if let pending {
                // A host can repeat the held state before delivering the actual release.
                // Keep the original press time; another physical modifier still cancels below.
                if keyCode == pending.keyCode, previousModifiers == expected,
                   flags == expected, timestamp >= pending.timestamp { return false }
                cancel()
                let duration = timestamp - pending.timestamp
                return keyCode == pending.keyCode && flags.isEmpty
                    && duration >= 0 && duration <= Self.maximumDuration
            }
            if previousModifiers.isEmpty, flags == expected,
               DirectInputShortcut.modifier(for: keyCode) == expected {
                pending = (keyCode, timestamp)
            }
        default:
            cancel()
        }
        return false
    }
}
