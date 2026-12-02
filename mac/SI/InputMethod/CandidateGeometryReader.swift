import Foundation

enum CandidateGeometryReader {
    /// Use IMK's candidate-window geometry at the current inline composition start,
    /// as Squirrel does. Document firstRect geometry can be on-screen but misplaced.
    /// Nil means the request became obsolete; invalid geometry clears the old anchor.
    static func read(isCurrent: () -> Bool,
                     inlineRectangle: (Int) -> CGRect) -> CGRect? {
        guard isCurrent() else { return nil }
        let rect = inlineRectangle(0)
        guard isCurrent() else { return nil }
        return rect
    }
}
