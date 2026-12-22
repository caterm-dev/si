import Foundation

public struct AppLearningDataPage: Sendable {
    public let entries: [AppLearningDataEntry]
    public let total: Int
    public let revision: UInt64
    public let updated: Date
    public let words: Int
    public let grams: Int
}
