import Foundation
import Testing
@testable import SICore

struct QuickCommandTests {
    @Test func onlyExactEnabledCommandsMatch() {
        var config = QuickCommandConfiguration()
        #expect(config.command(for: "uuid") == .uuid)
        #expect(config.command(for: "date") == .date)
        #expect(config.command(for: "time") == .time)
        #expect(config.command(for: "pwd") == .pwd)
        for text in ["UUID", "uuidx", "myuuid", " date", "Time", "timer", "time ", "pwd ", ""] {
            #expect(config.command(for: text) == nil)
        }
        config.uuidEnabled = false
        #expect(config.command(for: "uuid") == nil)
        #expect(config.command(for: "date") == .date)
        config.enabled = false
        #expect(config.command(for: "date") == nil)
        #expect(config.command(for: "time") == nil)
    }

    @Test func timeUsesLocal24HourClockIndependentlyOfDateSettings() throws {
        var config = QuickCommandConfiguration()
        config.dateEnabled = false
        config.dateFormat = .compact
        #expect(config.command(for: "time") == .time)
        let instant = Date(timeIntervalSince1970: 184)
        let east = try #require(TimeZone(secondsFromGMT: 9 * 3600))
        let west = try #require(TimeZone(secondsFromGMT: -5 * 3600))
        #expect(config.generate(.time, now: instant, timeZone: east) == "09:03:04")
        #expect(config.generate(.time, now: instant, timeZone: west) == "19:03:04")
    }

    @Test func generatedValuesHaveExpectedFormatsAndBounds() {
        var config = QuickCommandConfiguration()
        #expect(UUID(uuidString: config.generate(.uuid)) != nil)
        #expect(config.generate(.date, now: Date(timeIntervalSince1970: 0), timeZone: TimeZone(secondsFromGMT: 0)!) == "1970-01-01")
        config.dateFormat = .dateTime
        #expect(config.generate(.date, now: Date(timeIntervalSince1970: 0), timeZone: TimeZone(secondsFromGMT: 9 * 3600)!) == "1970-01-01 09:00:00")
        config.dateFormat = .compact
        #expect(config.generate(.date, now: Date(timeIntervalSince1970: 0), timeZone: TimeZone(secondsFromGMT: 0)!) == "19700101")
        for (requested, expected) in [(-1, 8), (8, 8), (20, 20), (64, 64), (1000, 64)] {
            config.passwordLength = requested
            let password = config.generate(.pwd)
            #expect(password.count == expected)
            #expect(password.allSatisfy { $0.isASCII && !$0.isWhitespace && !$0.isNewline })
        }
    }

    @Test(arguments: QuickCommandLetterCase.allCases, [(false, false), (false, true), (true, false), (true, true)])
    func passwordsRespectCharacterPolicy(letterCase: QuickCommandLetterCase, policy: (Bool, Bool)) throws {
        let (digits, symbols) = policy
        var config = QuickCommandConfiguration()
        config.passwordLetterCase = letterCase
        config.passwordIncludesDigits = digits
        config.passwordIncludesSymbols = symbols
        let special = Set("!@#$%^&*_-+=")
        for length in [8, 20, 64] {
            config.passwordLength = length
            for _ in 0..<32 {
                let password = config.generate(.pwd)
                let first = try #require(password.first)
                #expect(first.isASCII && first.isLetter)
                #expect(password.count == length)
                #expect(password.contains(where: \.isNumber) == digits)
                #expect(password.contains(where: { special.contains($0) }) == symbols)
                #expect(password.allSatisfy { $0.isASCII && ($0.isLetter || (digits && $0.isNumber) || (symbols && special.contains($0))) })
                #expect(password.contains(where: \.isUppercase) == (letterCase != .lowercase))
                #expect(password.contains(where: \.isLowercase) == (letterCase != .uppercase))
            }
        }
    }

    @Test func olderSettingsKeepTheirValuesWhenNewOptionsAreAdded() throws {
        let old = Data(#"{"enabled":false,"uuidEnabled":false,"dateEnabled":true,"passwordEnabled":true,"dateFormat":"yyyyMMdd","passwordLength":32}"#.utf8)
        let config = try JSONDecoder().decode(QuickCommandConfiguration.self, from: old)
        #expect(!config.enabled && !config.uuidEnabled)
        #expect(config.timeEnabled && config.command(for: "time") == nil)
        #expect(config.passwordLength == 32 && config.dateFormat == .compact)
        #expect(config.passwordLetterCase == .mixed)
        #expect(config.passwordIncludesDigits && config.passwordIncludesSymbols)
    }

}
