import AppKit
import Testing
@testable import SISettings

struct ModifierTapTests {
    @Test(arguments: [UInt16(59), 62, 58, 61, 55, 54, 56, 60])
    func eitherSideOfARecordedModifierTriggersOnlyOnRelease(code: UInt16) throws {
        let shortcut = try #require(DirectInputShortcut.singleModifierShortcut(keyCode: code))
        let flags = try #require(shortcut.singleModifier)
        var tap = ModifierTap()
        let result1 = tap.handle(type: .flagsChanged, keyCode: code, modifiers: [flags, .capsLock],
                            timestamp: 1, shortcut: shortcut)
        #expect(!result1)
        let result2 = tap.handle(type: .flagsChanged, keyCode: code, modifiers: .capsLock,
                          timestamp: 1.1, shortcut: shortcut)
        #expect(result2)
        let result3 = tap.handle(type: .flagsChanged, keyCode: code, modifiers: [],
                           timestamp: 1.2, shortcut: shortcut)
        #expect(!result3)
    }

    @Test func typingWithoutDeliveredKeyUpsDoesNotDisableLaterModifierTaps() {
        var tap = ModifierTap()
        for (code, time): (UInt16, Double) in [(0, 0.1), (1, 0.2), (2, 0.3)] {
            let typed = tap.handle(type: .keyDown, keyCode: code, modifiers: [], timestamp: time, shortcut: .default)
            #expect(!typed)
        }
        // IMK clients can omit ordinary key-up events even when requested.
        let press = tap.handle(type: .flagsChanged, keyCode: 59, modifiers: .control, timestamp: 1, shortcut: .default)
        #expect(!press)
        let release = tap.handle(type: .flagsChanged, keyCode: 59, modifiers: [], timestamp: 1.1, shortcut: .default)
        #expect(release)
        let nextPress = tap.handle(type: .flagsChanged, keyCode: 59, modifiers: .control, timestamp: 2, shortcut: .default)
        #expect(!nextPress)
        let nextRelease = tap.handle(type: .flagsChanged, keyCode: 59, modifiers: [], timestamp: 2.1, shortcut: .default)
        #expect(nextRelease)
    }

    @Test(arguments: [0.5, -0.1, Double.infinity, Double.nan])
    func longPressAndInvalidTimingNeverSwitch(duration: Double) {
        var tap = ModifierTap()
        let result4 = tap.handle(type: .flagsChanged, keyCode: 59, modifiers: .control, timestamp: 1, shortcut: .default)
        #expect(!result4)
        let result5 = tap.handle(type: .flagsChanged, keyCode: 59, modifiers: [], timestamp: 1 + duration, shortcut: .default)
        #expect(!result5)
    }

    @Test func controlCAndKeysHeldInACompleteAppKitStreamCannotSwitch() {
        for keyFirst in [true, false] {
            var tap = ModifierTap(receivesOrdinaryKeyUps: true)
            if keyFirst {
                let result6 = tap.handle(type: .keyDown, keyCode: 8, modifiers: [], timestamp: 0.9, shortcut: .default)
                #expect(!result6)
            }
            let result7 = tap.handle(type: .flagsChanged, keyCode: 59, modifiers: .control, timestamp: 1, shortcut: .default)
            #expect(!result7)
            if !keyFirst {
                let result8 = tap.handle(type: .keyDown, keyCode: 8, modifiers: .control, timestamp: 1.01, shortcut: .default)
                #expect(!result8)
            }
            let result9 = tap.handle(type: .keyUp, keyCode: 8, modifiers: .control, timestamp: 1.05, shortcut: .default)
            #expect(!result9)
            let result10 = tap.handle(type: .flagsChanged, keyCode: 59, modifiers: [], timestamp: 1.1, shortcut: .default)
            #expect(!result10)
            let result11 = tap.handle(type: .flagsChanged, keyCode: 59, modifiers: .control, timestamp: 2, shortcut: .default)
            #expect(!result11)
            let result12 = tap.handle(type: .flagsChanged, keyCode: 59, modifiers: [], timestamp: 2.1, shortcut: .default)
            #expect(result12)
        }
    }

    @Test func aChordCancelsOnlyItsOwnGestureWhenTheHostOmitsOrdinaryKeyUps() {
        var tap = ModifierTap()
        let press = tap.handle(type: .flagsChanged, keyCode: 59, modifiers: .control, timestamp: 1, shortcut: .default)
        #expect(!press)
        let chord = tap.handle(type: .keyDown, keyCode: 8, modifiers: .control, timestamp: 1.01, shortcut: .default)
        #expect(!chord)
        let release = tap.handle(type: .flagsChanged, keyCode: 59, modifiers: [], timestamp: 1.1, shortcut: .default)
        #expect(!release)
        let nextPress = tap.handle(type: .flagsChanged, keyCode: 59, modifiers: .control, timestamp: 2, shortcut: .default)
        #expect(!nextPress)
        let nextRelease = tap.handle(type: .flagsChanged, keyCode: 59, modifiers: [], timestamp: 2.1, shortcut: .default)
        #expect(nextRelease)
    }

    @Test(arguments: [NSEvent.EventType.leftMouseDown, .rightMouseDown, .otherMouseDown, .leftMouseDragged, .scrollWheel])
    func mouseActionsCancelTheTap(type: NSEvent.EventType) {
        var tap = ModifierTap()
        let result13 = tap.handle(type: .flagsChanged, keyCode: 59, modifiers: .control, timestamp: 1, shortcut: .default)
        #expect(!result13)
        let result14 = tap.handle(type: type, keyCode: 0, modifiers: .control, timestamp: 1.05, shortcut: .default)
        #expect(!result14)
        let result15 = tap.handle(type: .flagsChanged, keyCode: 59, modifiers: [], timestamp: 1.1, shortcut: .default)
        #expect(!result15)
    }

    @Test func heldMouseButtonsOtherModifiersAndBothControlsCancelTheTap() {
        for mouseAtStart in [true, false] {
            var tap = ModifierTap()
            let result16 = tap.handle(type: .flagsChanged, keyCode: 59, modifiers: .control,
                               timestamp: 1, shortcut: .default, mouseButtons: mouseAtStart ? 1 : 0)
            #expect(!result16)
            let result17 = tap.handle(type: .flagsChanged, keyCode: 59, modifiers: [],
                               timestamp: 1.1, shortcut: .default, mouseButtons: mouseAtStart ? 0 : 1)
            #expect(!result17)
        }
        for otherCode: UInt16 in [55, 58, 56, 62, 57] {
            var tap = ModifierTap()
            let result18 = tap.handle(type: .flagsChanged, keyCode: 59, modifiers: .control, timestamp: 1, shortcut: .default)
            #expect(!result18)
            let other = DirectInputShortcut.modifier(for: otherCode) ?? .capsLock
            let result19 = tap.handle(type: .flagsChanged, keyCode: otherCode, modifiers: [.control, other],
                               timestamp: 1.02, shortcut: .default)
            #expect(!result19)
            let result20 = tap.handle(type: .flagsChanged, keyCode: otherCode, modifiers: .control, timestamp: 1.04, shortcut: .default)
            #expect(!result20)
            let result21 = tap.handle(type: .flagsChanged, keyCode: 59, modifiers: [], timestamp: 1.1, shortcut: .default)
            #expect(!result21)
        }
    }

    @Test func cancellationFocusResetAndShortcutChangesRejectAnOldRelease() throws {
        var tap = ModifierTap()
        let result22 = tap.handle(type: .flagsChanged, keyCode: 59, modifiers: .control, timestamp: 1, shortcut: .default)
        #expect(!result22)
        tap.cancel()
        let result23 = tap.handle(type: .flagsChanged, keyCode: 59, modifiers: [], timestamp: 1.1, shortcut: .default)
        #expect(!result23)
        tap = ModifierTap()
        let result24 = tap.handle(type: .flagsChanged, keyCode: 59, modifiers: [], timestamp: 1.2, shortcut: .default)
        #expect(!result24)
        let option = try #require(DirectInputShortcut.singleModifierShortcut(keyCode: 58))
        let result25 = tap.handle(type: .flagsChanged, keyCode: 59, modifiers: .control, timestamp: 2, shortcut: option)
        #expect(!result25)
        let result26 = tap.handle(type: .flagsChanged, keyCode: 59, modifiers: [], timestamp: 2.1, shortcut: option)
        #expect(!result26)
        let chord = DirectInputShortcut(keyCode: 34, modifiers: NSEvent.ModifierFlags.control.rawValue, keyLabel: "I")
        let result27 = tap.handle(type: .flagsChanged, keyCode: 59, modifiers: .control, timestamp: 3, shortcut: chord)
        #expect(!result27)
        let result28 = tap.handle(type: .flagsChanged, keyCode: 59, modifiers: [], timestamp: 3.1, shortcut: chord)
        #expect(!result28)
    }
}
