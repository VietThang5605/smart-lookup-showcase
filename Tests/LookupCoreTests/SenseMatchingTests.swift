import AIClient
import Foundation
import LookupCore
import Store
import Testing

/// One learner's app over one database: looks up and saves as the popup does.
@MainActor
struct Learner {
    let database = temporaryDatabase()

    /// The finished **Lookup** and the requests it needed.
    func lookUp(_ selection: String, in page: String?, _ responses: Response..., at occurrence: Int = 0) async throws -> (lookup: Lookup, requests: [URLRequest]) {
        let store = SQLiteStore(at: database)
        let (engine, transport) = makeEngine(responses, capturing: selecting(selection, in: page, at: occurrence), history: store, vocabulary: store)
        return (try #require(await updates { await engine.lookUp(onUpdate: $0) }.last?.lookup), transport.requests)
    }

    func vocabulary(_ responses: Response...) -> Vocabulary { self.vocabulary(responses) }
    func vocabulary(_ responses: [Response]) -> Vocabulary {
        LookupCoreTests.vocabulary(in: database, answering: responses)
    }

    /// Saves "put up with" from one sentence.
    func savePutUpWith() async throws {
        let first = try await lookUp("put", in: "She put up with the noise.", .putUpWith).lookup
        try await vocabulary().save(first)
    }

    /// As `lookUp`, in an app that does not say which occurrence was selected.
    func lookUpUnclear(_ selection: String, in page: String, _ response: Response) async throws -> Lookup {
        let captured = CapturedSelection(
            selection: selection, passage: Passage(text: page, selectionOffset: 0, offsetIsExact: false), sourceApp: preview
        )
        let store = SQLiteStore(at: database)
        let (engine, _) = makeEngine([response], capturing: captured, history: store, vocabulary: store)
        return try #require(await updates { await engine.lookUp(onUpdate: $0) }.last?.lookup)
    }

    /// Saves into a matched entry, then presses "Different meaning".
    func saveAndSeparate(_ lookup: Lookup, times: Int = 1) async throws {
        guard case .addedSentence(let entry, _) = try await vocabulary().save(lookup) else {
            Issue.record("expected the sentence to be added to a matched entry")
            return
        }
        for _ in 0..<times { try vocabulary().separate(lookup, from: entry) }
    }

    /// Looks up "put up with" in another sentence, where the model chooses `match`.
    func meetAgain(match: String?) async throws -> Lookup {
        try await lookUp("put", in: "I cannot put up with this heat.",
                         answer("put up with", "To tolerate it.", "phrasal verb", match: match)).lookup
    }
}

@MainActor @Suite struct Candidates {
    let learner = Learner()

    /// Whether looking up `selection` offers the saved "put up with" to the model.
    func offered(_ selection: String, in page: String?) async throws -> Bool {
        let requests = try await learner.lookUp(selection, in: page, answer("x", "x", match: "0")).requests
        return try message(requests.first).contains("1. put up with (phrasal verb): To accept something")
    }

    @Test func areSavedSensesThatShareAWordWithTheSelection() async throws {
        try await learner.savePutUpWith()
        #expect(try await offered("put", in: "I cannot put up with this heat."))
        #expect(try await offered("up", in: "Do not put up with it any longer."))
        #expect(try await offered("Put", in: nil))
        #expect(try await !offered("heat", in: "I cannot put up with this heat."))
    }

    @Test func areFoundByBaseForm() async throws {
        let first = try await learner.lookUp("take", in: "They take him seriously.", answer("take someone seriously", "To respect.", "idiom")).lookup
        try await learner.vocabulary().save(first)
        let requests = try await learner.lookUp("took", in: "Nobody took the threat seriously.", answer("x", "x", match: "0")).requests
        #expect(try message(requests.first).contains("1. take someone seriously (idiom): To respect."))
    }

    /// Forms that macOS does not trace back to their base form, or traces to the wrong one.
    @Test(arguments: [
        ("broke", "Our car broke down on the way.", "break down"),
        ("bit", "In the end he bit the bullet.", "bite the bullet"),
        ("found", "They found out the truth.", "find out"),
        ("fell", "The plan fell through.", "fall through"),
        ("saw", "She saw through his lies.", "see through"),
        ("wound", "We wound up in Paris.", "wind up"),
        ("feet", "He got cold feet before the wedding.", "get cold feet"),
    ])
    func areFoundByIrregularForms(_ selection: String, _ page: String, _ expression: String) async throws {
        let first = try await learner.lookUp(selection, in: page, answer(expression, "x")).lookup
        try await learner.vocabulary().save(first)
        let requests = try await learner.lookUp(selection, in: "Again: \(page)", answer("x", "x", match: "0")).requests
        #expect(try message(requests.first).contains("1. \(expression) ("))
    }

    @Test func includeAnExpressionOfCommonWordsFoundWholeInTheSentence() async throws {
        let first = try await learner.lookUp("up to", in: "Is she up to the job?", answer("be up to", "To be able.", "phrase")).lookup
        try await learner.vocabulary().save(first)
        let requests = try await learner.lookUp("what he is up to", in: "Nobody knows what he is up to.", answer("x", "x", match: "0")).requests
        #expect(try message(requests.first).contains("1. be up to"))
    }

    @Test func areNotSentWhenThereAreNone() async throws {
        let requests = try await learner.lookUp("put", in: "She put up with the noise.", .putUpWith).requests
        #expect(try !message(requests.first).contains("Saved"))
        let body = String(decoding: try #require(requests.first?.httpBody), as: UTF8.self)
        #expect(!body.contains("saved_sense"))
    }

    @Test func putTheLikeliestFirstWhenThereAreMany() async throws {
        try await learner.savePutUpWith()
        for i in 0..<15 {
            // Every one shares "put", but is not in the sentence looked up later.
            let page = "Please put the number\(i) away."
            let lookup = try await learner.lookUp("number\(i)", in: page, answer("put number\(i)", "x")).lookup
            try await learner.vocabulary().save(lookup)
        }
        let requests = try await learner.lookUp("put", in: "I cannot put up with this heat.", answer("x", "x", match: "0")).requests
        let sent = try message(requests.first)
        #expect(sent.contains("1. put up with (phrasal verb)"))
        #expect(sent.contains("\n10. "))
        #expect(!sent.contains("\n11. "))
    }
}

@MainActor @Suite struct MeetingASavedSense {
    let learner = Learner()

    @Test func showsItAsSavedAndChangesNothing() async throws {
        try await learner.savePutUpWith()
        let again = try await learner.meetAgain(match: "1")
        #expect(try learner.vocabulary().status(of: again) == .matched(sentences: 1))
        #expect(try learner.vocabulary().entries().map(\.encounters.count) == [1])
    }

    @Test func savesTheNewSentenceUnderTheSameEntry() async throws {
        try await learner.savePutUpWith()
        let again = try await learner.meetAgain(match: "1")
        #expect(try await learner.vocabulary().save(again) == .addedSentence(entry: 1, sentences: 2))
        let entries = try learner.vocabulary().entries()
        #expect(entries.map(\.meaning) == [putUpWith], "the saved Explanation stays")
        #expect(entries.first?.encounters.map(\.sentence) == ["She put up with the noise.", "I cannot put up with this heat."])
        #expect(try learner.vocabulary().status(of: again) == .saved(sentences: 2))
    }

    @Test func doesNotCountTheSameSentenceTwice() async throws {
        try await learner.savePutUpWith()
        let again = try await learner.meetAgain(match: "1")
        try await learner.vocabulary().save(again)
        #expect(try await learner.vocabulary().save(again) == .alreadySaved(sentences: 2))
        #expect(try learner.vocabulary().entries().map(\.encounters.count) == [2])
    }

    @Test(arguments: ["0", "2", "-1", "\"1\"", "1.5", "null", nil]) func createsAnEntryWhenNothingValidWasChosen(_ match: String?) async throws {
        try await learner.savePutUpWith()
        let again = try await learner.meetAgain(match: match)
        #expect(try learner.vocabulary().status(of: again) == .notSaved)
        #expect(try await learner.vocabulary().save(again) == .newEntry)
        #expect(try learner.vocabulary().entries().count == 2)
    }

    @Test func leavesAnotherSenseInTheSameSentenceToBeSaved() async throws {
        let page = "I booked a table to read my book."
        let verb = try await learner.lookUp("booked", in: page, answer("book", "To reserve.", "verb")).lookup
        try await learner.vocabulary().save(verb)
        let noun = try await learner.lookUp("book", in: page, answer("book", "Pages to read.", match: "0"), at: 1).lookup
        #expect(try learner.vocabulary().status(of: noun) == .notSaved)
        #expect(try await learner.vocabulary().save(noun) == .newEntry)
    }

    @Test func withoutContextNeedsNoSaving() async throws {
        try await learner.savePutUpWith()
        let bare = try await learner.lookUp("put up with", in: nil, answer("put up with", "x", match: "1")).lookup
        #expect(try learner.vocabulary().status(of: bare) == .saved(sentences: 1))
        #expect(try await learner.vocabulary().save(bare) == .alreadySaved(sentences: 1))
    }
}

@MainActor @Suite struct DifferentMeaning {
    let learner = Learner()

    @Test func movesTheSentenceToItsOwnEntry() async throws {
        try await learner.savePutUpWith()
        let again = try await learner.meetAgain(match: "1")
        try await learner.saveAndSeparate(again)
        let entries = try learner.vocabulary().entries(order: .oldestFirst)
        #expect(entries.map(\.meaning.explanation) == [putUpWith.explanation, "To tolerate it."])
        #expect(entries.map { $0.encounters.map(\.sentence) } == [["She put up with the noise."], ["I cannot put up with this heat."]])
    }

    @Test func isRememberedWhenTheLookupIsRepeated() async throws {
        try await learner.savePutUpWith()
        let again = try await learner.meetAgain(match: "1")
        try await learner.saveAndSeparate(again)
        let (repeated, requests) = try await learner.lookUp("put", in: "I cannot put up with this heat.")
        #expect(requests.isEmpty)
        #expect(try learner.vocabulary().status(of: repeated) == .saved(sentences: 1))
        #expect(try await learner.vocabulary().save(repeated) == .alreadySaved(sentences: 1))
        #expect(try learner.vocabulary().entries().count == 2)
    }

    @Test func movesTheFirstSentenceOfAnEntrySavedWithoutContext() async throws {
        let bare = try await learner.lookUp("put up with", in: nil, .putUpWith).lookup
        try await learner.vocabulary().save(bare)
        let again = try await learner.meetAgain(match: "1")
        try await learner.saveAndSeparate(again)
        #expect(try learner.vocabulary().entries(order: .oldestFirst).map(\.encounters.count) == [0, 1])
    }

    @Test func worksWhenItIsUnclearWhichOccurrenceWasSelected() async throws {
        try await learner.savePutUpWith()
        let unclear = try await learner.lookUpUnclear("put", in: "He put his bag down and put up with the heat.",
                                                      answer("put up with", "To tolerate it.", "phrasal verb", match: "1"))
        try await learner.saveAndSeparate(unclear)
        #expect(try learner.vocabulary().entries().map(\.encounters.count) == [1, 1])
    }

    @Test func twiceChangesNothingMore() async throws {
        try await learner.savePutUpWith()
        let again = try await learner.meetAgain(match: "1")
        try await learner.saveAndSeparate(again, times: 2)
        #expect(try learner.vocabulary().entries().map(\.encounters.count) == [1, 1])
    }
}

@MainActor @Suite struct SavingAnOlderLookup {
    let learner = Learner()

    /// Looked up before "put up with" was saved from another sentence, then repeated from history.
    func olderLookup() async throws -> Lookup {
        _ = try await learner.lookUp("put", in: "I cannot put up with this heat.", answer("put up with", "To tolerate it."))
        try await learner.savePutUpWith()
        let (repeated, requests) = try await learner.lookUp("put", in: "I cannot put up with this heat.")
        #expect(requests.isEmpty, "a repeated Lookup is still free")
        return repeated
    }

    @Test func matchesAgainWhenEntriesWereAdded() async throws {
        let older = try await olderLookup()
        #expect(try learner.vocabulary().status(of: older) == .notSaved)
        let saved = try await learner.vocabulary(answer("put up with", "x", match: "1")).save(older)
        #expect(saved == .addedSentence(entry: 1, sentences: 2))
        #expect(try learner.vocabulary().entries().count == 1)
    }

    @Test func savesNothingWhenMatchingFails() async throws {
        let older = try await olderLookup()
        await #expect(throws: ExplanationFailure.timedOut) {
            try await learner.vocabulary(Response(error: URLError(.timedOut))).save(older)
        }
        #expect(try learner.vocabulary().entries().map(\.encounters.count) == [1])
    }

    @Test func matchesAgainWhenAnotherSaveFinishesMeanwhile() async throws {
        // Both lookups are older than the saved "put away", so each save has to match again.
        let pages = ["I cannot put up with this heat.", "We put up with the delay."]
        var older: [Lookup] = []
        for page in pages { older.append(try await learner.lookUp("put", in: page, answer("put up with", "To tolerate.")).lookup) }
        let away = try await learner.lookUp("put", in: "Please put away the toys.", answer("put away", "To store.")).lookup
        try await learner.vocabulary().save(away)

        let vocabulary = learner.vocabulary(answer("put up with", "x", match: "0"), answer("put up with", "x", match: "0"),
                                            answer("put up with", "x", match: "1"))
        async let first = vocabulary.save(older[0])
        async let second = vocabulary.save(older[1])
        _ = try await (first, second)
        #expect(try learner.vocabulary().entries(order: .oldestFirst).map(\.encounters.count) == [1, 2])
    }

    @Test func doesNotMatchAgainWhenNothingChanged() async throws {
        try await learner.savePutUpWith()
        _ = try await learner.meetAgain(match: "1")
        let repeated = try await learner.lookUp("put", in: "I cannot put up with this heat.").lookup
        // No response is available, so another request would fail.
        #expect(try await learner.vocabulary().save(repeated) == .addedSentence(entry: 1, sentences: 2))
    }
}
