import ApplicationServices
import Foundation
import Testing
@testable import SIAppLearning

struct AppLearningTextContentTests {
    @Test func staticMessageUsesAccessibleTitleWhenValueIsMissing() throws {
        let message = "Synthetic message about a weekend trip."
        var requested: [String] = []
        let text = try AppLearningTextContent.read(role: "AXStaticText") { name in
            requested.append(name)
            if name == kAXTitleAttribute as String { return message as CFString }
            if name == kAXDescriptionAttribute as String { throw UnexpectedAttribute.description }
            return nil
        }
        #expect(text == message)
        #expect(requested == [kAXValueAttribute as String, kAXTitleAttribute as String])
    }

    @Test func staticMessageUsesDescriptionWithoutInventingOrNormalizingText() {
        let message = "  Synthetic e\u{301} message 👩🏽‍💻\nSecond line.  "
        let text = AppLearningTextContent.read(role: "AXStaticText") { name in
            switch name {
            case kAXValueAttribute as String: return " \n" as CFString
            case kAXTitleAttribute as String: return "\t" as CFString
            case kAXDescriptionAttribute as String: return NSAttributedString(string: message)
            default: return nil
            }
        }
        #expect(text.utf8.elementsEqual(message.utf8))
    }

    @Test func valueHasPriorityAndReadsNoAccessibleName() throws {
        let message = "  Synthetic original message.\n"
        let text = try AppLearningTextContent.read(role: "AXStaticText") { name in
            guard name == kAXValueAttribute as String else { throw UnexpectedAttribute.description }
            return NSAttributedString(string: message)
        }
        #expect(text.utf8.elementsEqual(message.utf8))
    }

    @Test(arguments: ["AXTextArea", "AXTextField", "AXSearchField", "AXListMarker", "AXButton", "AXGroup"])
    func otherRolesNeverLearnControlNamesOrPlaceholders(role: String) throws {
        let text = try AppLearningTextContent.read(role: role) { name in
            guard name == kAXValueAttribute as String else { throw UnexpectedAttribute.description }
            return nil
        }
        #expect(text.isEmpty)
    }

    @Test func missingStaticTextStaysEmptyAndReadFailuresRemainFailures() throws {
        #expect(AppLearningTextContent.read(role: "AXStaticText", attribute: { _ in nil }).isEmpty)
        do {
            _ = try AppLearningTextContent.read(role: "AXStaticText") { name in
                if name == kAXTitleAttribute as String { throw UnexpectedAttribute.description }
                return nil
            }
            Issue.record("A failed AX read must not become a successful partial snapshot")
        } catch UnexpectedAttribute.description {}
    }

    private enum UnexpectedAttribute: Error { case description }
}
