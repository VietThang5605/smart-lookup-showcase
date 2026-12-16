import Foundation
import LookupCore
import Testing

/// What is marked in the sentence under a **Lookup** or a saved **Encounter**.
@Suite struct MarkTests {
    private func marked(_ selection: String, at start: Int?, in sentence: String, of expression: String) -> String? {
        let encounter = Encounter(
            sentence: sentence, selection: selection, selectionStart: start, context: nil,
            sourceApp: preview, date: .now
        )
        return encounter.markInSentence(of: expression).map { "\(sentence[..<$0.lowerBound])[\(sentence[$0])]\(sentence[$0.upperBound...])" }
    }

    @Test func marksTheWholeExpressionAroundTheSelection() {
        #expect(marked("up", at: 8, in: "She put up with the noise.", of: "put up with") == "She [put up with] the noise.")
        #expect(marked("Put", at: 0, in: "Put up with it.", of: "put up with") == "[Put up with] it.")
    }

    @Test func marksTheSelectionWhenTheExpressionIsWordedDifferently() {
        #expect(marked("ran", at: 3, in: "We ran out of milk.", of: "run out of") == "We [ran] out of milk.")
    }

    @Test func marksTheOccurrenceThatWasSelected() {
        #expect(marked("book", at: 7, in: "Book a book.", of: "book") == "Book a [book].")
    }

    @Test func marksNothingWhenThePlaceIsUnknownOrDoesNotFit() {
        #expect(marked("book", at: nil, in: "Book a book.", of: "book") == nil)
        #expect(marked("book", at: 40, in: "Book a book.", of: "book") == nil)
        #expect(marked("book", at: 3, in: "Book a book.", of: "book") == nil)
    }
}
