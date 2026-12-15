import Foundation

enum ApplicationListFilter: CaseIterable, Identifiable, Sendable {
    case all
    case enabled
    case disabled

    var id: Self { self }

    var title: String {
        switch self {
        case .all: "All Applications"
        case .enabled: "Enabled"
        case .disabled: "Disabled"
        }
    }
}
