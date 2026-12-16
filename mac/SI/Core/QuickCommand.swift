import Foundation

public enum QuickCommand: String, Codable, CaseIterable, Sendable {
    case uuid, date, time, pwd

    public func matches(_ candidate: InputCandidate) -> Bool {
        !candidate.isPartial && !candidate.hasCompletion && candidate.text == rawValue
    }
}

public enum QuickCommandDateFormat: String, Codable, CaseIterable, Sendable {
    case date = "yyyy-MM-dd"
    case dateTime = "yyyy-MM-dd HH:mm:ss"
    case compact = "yyyyMMdd"
}

public enum QuickCommandLetterCase: String, Codable, CaseIterable, Sendable {
    case mixed, lowercase, uppercase
}

/// Only configuration persists. Generated values live in the current client session.
public struct QuickCommandConfiguration: Codable, Equatable, Sendable {
    public var enabled = true
    public var uuidEnabled = true
    public var dateEnabled = true
    public var timeEnabled = true
    public var passwordEnabled = true
    public var dateFormat: QuickCommandDateFormat = .date
    public var passwordLength = 20
    public var passwordLetterCase: QuickCommandLetterCase = .mixed
    public var passwordIncludesDigits = true
    public var passwordIncludesSymbols = true

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case enabled, uuidEnabled, dateEnabled, timeEnabled, passwordEnabled, dateFormat, passwordLength
        case passwordLetterCase, passwordIncludesDigits, passwordIncludesSymbols
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try values.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        uuidEnabled = try values.decodeIfPresent(Bool.self, forKey: .uuidEnabled) ?? true
        dateEnabled = try values.decodeIfPresent(Bool.self, forKey: .dateEnabled) ?? true
        timeEnabled = try values.decodeIfPresent(Bool.self, forKey: .timeEnabled) ?? true
        passwordEnabled = try values.decodeIfPresent(Bool.self, forKey: .passwordEnabled) ?? true
        dateFormat = try values.decodeIfPresent(QuickCommandDateFormat.self, forKey: .dateFormat) ?? .date
        passwordLength = min(64, max(8, try values.decodeIfPresent(Int.self, forKey: .passwordLength) ?? 20))
        passwordLetterCase = try values.decodeIfPresent(QuickCommandLetterCase.self, forKey: .passwordLetterCase) ?? .mixed
        passwordIncludesDigits = try values.decodeIfPresent(Bool.self, forKey: .passwordIncludesDigits) ?? true
        passwordIncludesSymbols = try values.decodeIfPresent(Bool.self, forKey: .passwordIncludesSymbols) ?? true
    }

    public func command(for input: String) -> QuickCommand? {
        guard enabled, let command = QuickCommand(rawValue: input) else { return nil }
        switch command {
        case .uuid: return uuidEnabled ? command : nil
        case .date: return dateEnabled ? command : nil
        case .time: return timeEnabled ? command : nil
        case .pwd: return passwordEnabled ? command : nil
        }
    }

    public func generate(_ command: QuickCommand, now: Date = Date(), timeZone: TimeZone = .current) -> String {
        switch command {
        case .uuid: return UUID().uuidString.lowercased()
        case .date, .time:
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.timeZone = timeZone
            formatter.dateFormat = command == .time ? "HH:mm:ss" : dateFormat.rawValue
            return formatter.string(from: now)
        case .pwd:
            // SystemRandomNumberGenerator uses the platform's secure random source.
            var random = SystemRandomNumberGenerator()
            let lower = Array("abcdefghijklmnopqrstuvwxyz")
            let upper = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
            let digits = Array("0123456789")
            let symbols = Array("!@#$%^&*_-+=")
            let letters: [Character]
            switch passwordLetterCase {
            case .mixed: letters = lower + upper
            case .lowercase: letters = lower
            case .uppercase: letters = upper
            }
            let first = letters.randomElement(using: &random)!
            var alphabet = letters
            var suffix: [Character] = []
            if passwordLetterCase == .mixed {
                // Guarantee both letter cases while keeping the first character a letter.
                suffix.append((first.isUppercase ? lower : upper).randomElement(using: &random)!)
            }
            if passwordIncludesDigits {
                alphabet += digits
                suffix.append(digits.randomElement(using: &random)!)
            }
            if passwordIncludesSymbols {
                alphabet += symbols
                suffix.append(symbols.randomElement(using: &random)!)
            }
            let length = min(64, max(8, passwordLength))
            while suffix.count < length - 1 {
                suffix.append(alphabet.randomElement(using: &random)!)
            }
            suffix.shuffle(using: &random)
            return String([first] + suffix)
        }
    }
}
