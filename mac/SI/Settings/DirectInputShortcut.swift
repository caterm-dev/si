import AppKit

/// Physical key identity; modifiers ignore Caps Lock and keyboard bookkeeping flags.
struct DirectInputShortcut: Codable, Equatable {
    let keyCode: UInt16
    let modifiers: UInt
    let keyLabel: String

    static let relevantModifiers: NSEvent.ModifierFlags = [.command, .control, .option, .shift]
    static let `default` = Self(keyCode: 59, modifiers: 0, keyLabel: "Control")

    static func modifier(for keyCode: UInt16) -> NSEvent.ModifierFlags? {
        switch keyCode {
        case 59, 62: .control
        case 58, 61: .option
        case 55, 54: .command
        case 56, 60: .shift
        default: nil
        }
    }

    static func singleModifierShortcut(keyCode: UInt16) -> Self? {
        guard let flag = modifier(for: keyCode) else { return nil }
        let name: String
        let canonicalCode: UInt16
        switch flag {
        case .control: (name, canonicalCode) = ("Control", 59)
        case .option: (name, canonicalCode) = ("Option", 58)
        case .command: (name, canonicalCode) = ("Command", 55)
        default: (name, canonicalCode) = ("Shift", 56)
        }
        return Self(keyCode: canonicalCode, modifiers: 0, keyLabel: name)
    }

    var singleModifier: NSEvent.ModifierFlags? {
        modifiers == 0 ? Self.modifier(for: keyCode) : nil
    }

    var isValid: Bool {
        if singleModifier != nil { return Self.singleModifierShortcut(keyCode: keyCode)?.keyLabel == keyLabel }
        return Self.modifier(for: keyCode) == nil && keyCode < 128 && !keyLabel.isEmpty && keyLabel.utf8.count <= 32
            && modifiers & ~Self.relevantModifiers.rawValue == 0
            && !NSEvent.ModifierFlags(rawValue: modifiers).intersection([.command, .control, .option]).isEmpty
    }

    var displayName: String {
        if singleModifier != nil {
            return Self.singleModifierShortcut(keyCode: keyCode)?.keyLabel ?? keyLabel
        }
        let flags = NSEvent.ModifierFlags(rawValue: modifiers)
        return (flags.contains(.control) ? "⌃" : "") + (flags.contains(.option) ? "⌥" : "")
            + (flags.contains(.shift) ? "⇧" : "") + (flags.contains(.command) ? "⌘" : "") + keyLabel
    }

    func matches(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> Bool {
        singleModifier == nil && self.keyCode == keyCode && self.modifiers == modifiers.intersection(Self.relevantModifiers).rawValue
    }

    static func recording(_ event: NSEvent) -> Self? {
        guard !event.isARepeat, let text = event.characters(byApplyingModifiers: []),
              text.count == 1, let scalar = text.unicodeScalars.first,
              !CharacterSet.controlCharacters.contains(scalar), !(0xF700...0xF8FF).contains(scalar.value),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let shortcut = Self(keyCode: event.keyCode,
                            modifiers: event.modifierFlags.intersection(relevantModifiers).rawValue,
                            keyLabel: text.uppercased())
        return shortcut.isValid ? shortcut : nil
    }
}
