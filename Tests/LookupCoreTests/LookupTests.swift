import CoreGraphics
import LookupCore
import Testing

/// Stands in for the frontmost app: returns what Accessibility would have read.
struct FakeCapture: SelectionCapturing {
    var result: CaptureResult
    func captureSelection(excluding excluded: Set<String>) async -> CaptureResult { result }
}

let preview = SourceApp(name: "Preview", bundleID: "com.apple.Preview")

/// Captures `selection` from `passage`. `at` picks which occurrence was selected (0-based).
func lookUp(_ selection: String, in passage: String?, at occurrence: Int = 0) async -> LookupOutcome {
    var captured = CapturedSelection(selection: selection, sourceApp: preview)
    if let passage {
        captured.passage = Passage(text: passage, selectionOffset: offset(of: selection, in: passage, occurrence: occurrence))
    }
    return await lookUp(captured)
}

/// The last thing the popup shows for a captured selection.
func lookUp(_ captured: CapturedSelection) async -> LookupOutcome {
    let (engine, _) = await makeEngine([.putUpWith], capturing: captured)
    return await updates { await engine.lookUp(onUpdate: $0) }.last!
}

func offset(of needle: String, in text: String, occurrence: Int) -> Int {
    var from = text.startIndex, found = 0
    while let r = text.range(of: needle, range: from..<text.endIndex) {
        if found == occurrence { return text.utf16.distance(from: text.startIndex, to: r.lowerBound) }
        found += 1
        from = r.upperBound
    }
    preconditionFailure("occurrence \(occurrence) of \(needle) not found")
}

extension LookupOutcome {
    var lookup: Lookup? { if case .found(let l) = self { l } else { nil } }
}

@Suite struct Sentences {
    @Test func joinsASentenceWrappedOverSeveralLines() async {
        let outcome = await lookUp("tabled", in: "First one here. The committee\ntabled the proposal\nuntil spring. Then they left.")
        #expect(outcome.lookup?.sentence == "The committee tabled the proposal until spring.")
    }

    @Test func showsTheSentenceOfTheSelectedOccurrenceOfARepeatedWord() async {
        let page = "I put it down. She put up with the noise. Put it there."
        let outcome = await lookUp("put", in: page, at: 1)
        #expect(outcome.lookup?.sentence == "She put up with the noise.")
    }

    @Test func usesTheNearestOccurrenceWhenTheAppReportsOnlyAnApproximatePosition() async {
        // Tagged PDFs report the selection's text piece, not its exact offset.
        let page = "The bank was closed.\nIt rained. We sat on the river bank all day."
        let pieceStart = offset(of: "It rained", in: page, occurrence: 0)
        let captured = CapturedSelection(selection: "bank", passage: Passage(text: page, selectionOffset: pieceStart), sourceApp: preview)
        let outcome = await lookUp(captured)
        #expect(outcome.lookup?.sentence == "We sat on the river bank all day.")
    }

    @Test func prefersAWholeWordWhenTheAppReportsOnlyAnApproximatePosition() async {
        let page = "The computer broke. She put up with it."
        let captured = CapturedSelection(selection: "put", passage: Passage(text: page, selectionOffset: 0), sourceApp: preview)
        #expect(await lookUp(captured).lookup?.sentence == "She put up with it.")
    }

    @Test func keepsAPartOfAWordThatWasSelectedExactly() async {
        let outcome = await lookUp("put", in: "The computer broke. She put up with it.")
        #expect(outcome.lookup?.sentence == "The computer broke.")
    }

    @Test func keepsListItemsApart() async {
        let page = "Benefits:\n• It saves time\n• It cuts costs\n1. It is cheap\n2. It scales well"
        #expect(await lookUp("cuts", in: page).lookup?.sentence == "It cuts costs")
        #expect(await lookUp("cheap", in: page).lookup?.sentence == "It is cheap")
    }

    @Test func keepsTableCellsApart() async {
        let table = "Feature\nBenefit\nCaching\nReduces latency for\nrepeat requests\nSharding\nSpreads load across servers"
        #expect(await lookUp("latency", in: table).lookup?.sentence == "Reduces latency for repeat requests")
        #expect(await lookUp("Sharding", in: table).lookup?.sentence == "Sharding")
    }

    @Test func joinsAWrapBeforeACapitalizedWordInProse() async {
        let page = "Last year the committee decided to hold its annual meeting with\nAlice in charge of the agenda. It went well."
        #expect(await lookUp("agenda", in: page).lookup?.sentence
            == "Last year the committee decided to hold its annual meeting with Alice in charge of the agenda.")
    }

    @Test func keepsAHyphenatedWordWholeAcrossALineBreak() async {
        let page = "This is a well-\nknown result in the field. More follows."
        #expect(await lookUp("result", in: page).lookup?.sentence == "This is a well-known result in the field.")
    }

    @Test func findsAPhraseSelectedAcrossALineBreak() async {
        let page = "She could not put up\nwith the noise any longer. Then she moved."
        let outcome = await lookUp("put up\nwith", in: page)
        #expect(outcome.lookup?.selection == "put up with")
        #expect(outcome.lookup?.sentence == "She could not put up with the noise any longer.")
    }
}

@Suite struct SelectionSize {
    @Test func acceptsAPhraseOfEightWords() async {
        let phrase = "the straw that broke the camel's back again"
        #expect(await lookUp(phrase, in: "It was \(phrase) for him.").lookup?.selection == phrase)
    }

    @Test func refusesASelectionOfNineWords() async {
        let phrase = "the straw that broke the camel's back once again"
        #expect(await lookUp(phrase, in: "It was \(phrase) for him.") == .selectionTooLong)
    }
}

extension SelectionSize {
    @Test func refusesLongTextWithoutSpaces() async {
        let blob = String(repeating: "x", count: 5_000)
        #expect(await lookUp(blob, in: "Token: \(blob) end.") == .selectionTooLong)
    }
}

@Suite struct Context {
    @Test func isTheSentencePlusOneOnEachSide() async {
        let page = "It was late. Rain fell.\nThe committee tabled the proposal. Everyone went home. Nobody spoke."
        #expect(await lookUp("tabled", in: page).lookup?.context
            == "Rain fell. The committee tabled the proposal. Everyone went home.")
    }

    @Test func hasNoSideWhereThePassageEnds() async {
        #expect(await lookUp("tabled", in: "They tabled it. Then left.").lookup?.context == "They tabled it. Then left.")
    }

    @Test func trimsLongNeighboursToTheirNearestWords() async {
        let filler = String(repeating: "word ", count: 120) // 600 characters
        let page = "Early \(filler)late end. The committee tabled the proposal. Next start \(filler)final words."
        let context = await lookUp("tabled", in: page).lookup?.context ?? ""
        #expect(context.count <= 1_000)
        #expect(context.hasPrefix("…"))
        #expect(context.hasSuffix("…"))
        #expect(context.contains("late end. The committee tabled the proposal. Next start"))
        #expect(!context.contains("Early"))
        #expect(!context.contains("final"))
    }

    @Test func centresOnTheSelectionWhenTheSentenceAloneIsTooLong() async {
        let filler = String(repeating: "cell ", count: 300) // 1,500 characters
        let lookup = await lookUp("tabled", in: "\(filler)tabled \(filler)").lookup
        #expect((lookup?.context ?? "").count <= 1_000)
        #expect((lookup?.sentence ?? "").count <= 1_000)
        #expect(lookup?.context?.contains("cell tabled cell") == true)
        #expect(lookup?.sentence?.contains("cell tabled cell") == true)
    }

    @Test func isMissingWhenTheAppExposesOnlyTheSelection() async {
        let lookup = await lookUp("tabled", in: nil).lookup
        #expect(lookup?.selection == "tabled")
        #expect(lookup?.sentence == nil)
        #expect(lookup?.context == nil)
    }

    @Test func isMissingWhenThePassageDoesNotContainTheSelection() async {
        let captured = CapturedSelection(selection: "tabled", passage: Passage(text: "Something else entirely.", selectionOffset: 0), sourceApp: preview)
        let lookup = await lookUp(captured).lookup
        #expect(lookup?.sentence == nil)
        #expect(lookup?.context == nil)
    }
}
