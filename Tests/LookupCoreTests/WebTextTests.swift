import LookupCore
import Testing

/// What a browser reports: the text of an element, and the part before the selection.
func lookUpOnPage(_ selection: String, _ text: String, before: String) async -> Lookup? {
    let passage = Passage(webText: text, before: before, selection: selection)
    return await lookUp(CapturedSelection(selection: selection, passage: passage, sourceApp: preview)).lookup
}

@Suite struct WebPages {
    @Test func keepParagraphsWithoutAFullStopApart() async {
        let item = "Use the new cache for every service that you run in production"
        let lookup = await lookUpOnPage("cache", "\(item)\nRestart each server once", before: "Use the new ")
        #expect(lookup?.sentence == item)
        #expect(lookup?.context == "\(item) Restart each server once")
    }

    @Test func joinASentenceTypedOverTwoLines() async {
        let lookup = await lookUpOnPage("queues", "It talks to caches or\nmessage queues. The end.", before: "It talks to caches or\nmessage ")
        #expect(lookup?.sentence == "It talks to caches or message queues.")
    }

    @Test func findTheSelectedOccurrenceWhenTheBrowserCountsLineBreaksDifferently() async {
        let text = "I put it down.\nShe put up with it.\nPut it there, or put it here."
        // One character too many: the occurrence at or after this offset is the wrong one.
        let lookup = await lookUpOnPage("put", text, before: "I put it down.\n\nShe ")
        #expect(lookup?.sentence == "She put up with it.")
    }

    @Test func showAWordThatThePageDrawsSeveralTimesOnce() async {
        let lookup = await lookUpOnPage("cache", "The cachecachecache is full. Clear it.", before: "The cache")
        #expect(lookup?.sentence == "The cache is full.")
        #expect(lookup?.selectionStart == 4)
    }

    /// Antigravity reports U+FFFC characters, the placeholder for embedded objects such as icons.
    @Test func leaveOutThePlaceholdersOfImages() async {
        let images = "\u{FFFC}\u{FFFC}"
        let lookup = await lookUpOnPage(
            "were\u{FFFC}reluctant", "Pick up here?\n\(images)They were\u{FFFC}reluctant to sell. Nobody asked.",
            before: "Pick up here?\n\(images)They ")
        #expect(lookup?.selection == "were reluctant")
        #expect(lookup?.sentence == "They were reluctant to sell.")
        #expect(lookup?.selectionStart == 5)
        #expect(lookup?.context == "Pick up here? They were reluctant to sell. Nobody asked.")
    }

    @Test func areNotReadFurtherBecauseOfAnImageInTheSelection() throws {
        let selection = "the\u{FFFC}cache"
        let passage = Passage(webText: "Setup.\nRead about \(selection) first.\nNext", before: "Setup.\nRead about ", selection: selection)
        #expect(try #require(passage).hasFullContext(for: selection))
    }

    @Test func findTheSelectedOccurrenceWhenTheSelectionStartsWithImages() async {
        let images = String(repeating: "\u{FFFC}", count: 12)
        let lookup = await lookUpOnPage("\(images)cache", "Old cache.\n\(images)cache is new.", before: "Old cache.\n")
        #expect(lookup?.sentence == "cache is new.")
    }

    @Test func haveNoContextWhenOnlyImagesSurroundTheSelection() async {
        #expect(await lookUpOnPage("cache", "\u{FFFC}cache\u{FFFC}", before: "\u{FFFC}")?.sentence == nil)
    }

    @Test func haveNoContextWhenTheTextLacksTheSelection() async {
        #expect(await lookUpOnPage("cache", "Something else.", before: "")?.sentence == nil)
    }

    @Test func haveNoContextWhenTheSelectionIsAllThereIs() async {
        let lookup = await lookUpOnPage("cache", " cache\n", before: " ")
        #expect(lookup?.selection == "cache")
        #expect(lookup?.sentence == nil)
    }

    @Test func areCutAroundTheSelectionWhenTheyAreVeryLong() async {
        let line = "Some filler text stands here.\n", filler = String(repeating: line, count: 2_000)
        let before = "\(filler)Read about the "
        let passage = Passage(webText: "\(before)cache first.\n\(filler)", before: before, selection: "cache")
        #expect((passage?.text.count ?? 0) < 5_000)
        #expect(await lookUpOnPage("cache", "\(before)cache first.\n\(filler)", before: before)?.context
            == "Some filler text stands here. Read about the cache first. Some filler text stands here.")
    }

    /// The app reads outwards from the selection, past links and inline code, until this holds.
    @Test(arguments: [
        ("the cache", false), // the link itself
        ("Read about the cache", false),
        ("Read about the cache before you start.", false),
        ("Setup\nRead about the cache before you start.", false),
        ("Setup\nRead about the cache before you start.\nNext", true),
    ])
    func areReadUntilTheSentenceHasANeighbourOnEachSide(_ text: String, _ isEnough: Bool) throws {
        let before = String(text.prefix(upTo: try #require(text.range(of: "cache")).lowerBound))
        #expect(try #require(Passage(webText: text, before: before, selection: "cache")).hasFullContext(for: "cache") == isEnough)
    }
}
