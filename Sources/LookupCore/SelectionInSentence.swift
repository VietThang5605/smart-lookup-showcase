import Foundation


public extension Lookup {
    /// What to mark in `sentence`: the whole **Expression** where it was met, or only the
    /// **Selection** when the expression is worded differently there. Nil when the place is unknown.
    var markInSentence: Range<String.Index>? {
        let expression: String? = switch answer {
        case .partial(let meaning), .explained(let meaning): meaning.expression
        case .loading, .failed: nil
        }
        return sentence?.mark(selection, at: selectionStart, in: expression)
    }
}

public extension Encounter {
    /// As `Lookup.markInSentence`. `expression` is the one it was saved under.
    func markInSentence(of expression: String) -> Range<String.Index>? {
        sentence.mark(selection, at: selectionStart, in: expression)
    }
}

private extension String {
    func mark(_ selection: String, at start: Int?, in expression: String?) -> Range<Index>? {
        guard let start, start >= 0, !selection.isEmpty,
              let lower = index(startIndex, offsetBy: start, limitedBy: endIndex),
              let upper = index(lower, offsetBy: selection.count, limitedBy: endIndex),
              self[lower..<upper] == selection else { return nil }
        let selected = lower..<upper
        guard let expression, !expression.isEmpty else { return selected }
        var rest = startIndex..<endIndex
        while let found = range(of: expression, options: .caseInsensitive, range: rest) {
            if found.lowerBound <= lower, found.upperBound >= upper { return found }
            rest = index(after: found.lowerBound)..<endIndex
        }
        return selected
    }
}
