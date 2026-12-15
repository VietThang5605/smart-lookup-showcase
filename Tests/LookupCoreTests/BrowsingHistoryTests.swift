import AIClient
import Foundation
import LookupCore
import Store
import Testing

private let day: TimeInterval = 86_400
private let start = Date(timeIntervalSince1970: 1_796_000_000)

extension Learner {
    func history(at date: Date = start) -> LookupHistory {
        LookupHistory(store: SQLiteStore(at: database), now: { date })
    }

    func vocabulary(over transport: FakeTransport) -> Vocabulary {
        Vocabulary(store: SQLiteStore(at: database), explainer: ChatClient(transport: transport) { _ in "sk-test" })
    }

    /// Looks up "put up with" in `page` on a given day. Without a response, only a stored answer can be shown.
    @discardableResult
    func meet(_ page: String, onDay days: Double = 0, _ responses: Response...) async throws -> Lookup {
        let store = SQLiteStore(at: database)
        let (engine, _) = makeEngine(responses, capturing: selecting(page.contains("put") ? "put" : "Put", in: page), history: store, vocabulary: store,
                                     now: { start + days * day })
        return try #require(await updates { await engine.lookUp(onUpdate: $0) }.last?.lookup)
    }
}

private let noisy = "She put up with the noise.", hot = "I cannot put up with this heat."

@MainActor @Suite struct HistoryGroups {
    let learner = Learner()

    @Test func showEachExpressionOnceWithItsCountAndLastDate() async throws {
        try await learner.meet(noisy, .putUpWith)
        try await learner.meet("Put it on the table please.", onDay: 1, answer("put", "To place something.", "verb"))
        try await learner.meet(noisy, onDay: 2)
        try await learner.meet(hot, onDay: 3, answer("Put up with", "To tolerate.", "phrasal verb"))

        let groups = try learner.history(at: start + 3 * day).groups()
        #expect(groups.map(\.expression) == ["Put up with", "put"], "the latest first, ignoring case")
        #expect(groups.map(\.times) == [3, 1], "a reused answer counts too")
        #expect(groups.map(\.lastDate) == [start + 3 * day, start + day])
    }

    @Test func holdEachSentenceWithItsExplanationAndApp() async throws {
        try await learner.meet(noisy, .putUpWith)
        try await learner.meet(hot, onDay: 1, answer("put up with", "To tolerate.", "phrasal verb"))
        try await learner.meet(noisy, onDay: 2)

        let items = try #require(try learner.history(at: start + 2 * day).groups().first).items
        #expect(items.map(\.lookup.sentence) == [noisy, hot], "the latest first")
        #expect(items.map(\.meaning.explanation) == [putUpWith.explanation, "To tolerate."])
        #expect(items.map(\.sourceApps) == [[preview], [preview]])
        #expect(items.map(\.times) == [2, 1])
        #expect(items.map(\.date) == [start + 2 * day, start + day])
    }

    @Test func nameEveryAppTheSentenceWasMetIn() async throws {
        var elsewhere = noise
        elsewhere.sourceApp = SourceApp(name: "Claude", bundleID: nil)
        for captured in [noise, elsewhere, elsewhere] {
            _ = await lookUp(captured, storedAt: learner.database, answering: [.putUpWith], at: start)
        }
        let item = try #require(try learner.history().groups().first).latest
        #expect(item.sourceApps.map(\.name) == ["Claude", "Preview"], "the latest first")
    }

    @Test func keepTheSameShortTextInDifferentPlacesApart() async throws {
        for page in ["River\nput\nFlood plain", "Loan\nput\nInterest rate"] { try await learner.meet(page, .putUpWith) }
        #expect(try learner.history().groups().map(\.items.count) == [2])
    }
}

@MainActor @Suite struct SavingFromHistory {
    let learner = Learner()

    @Test func keepsTheSentenceOfThatLookup() async throws {
        try await learner.meet(noisy, .putUpWith)
        try await learner.meet(hot, onDay: 1, answer("put up with", "To tolerate.", "phrasal verb"))
        let group = try #require(try learner.history(at: start + day).groups().first)
        #expect(group.latest.lookup.sentence == hot)

        let older = group.items[1].lookup
        #expect(try learner.vocabulary().status(of: older) == .notSaved)
        #expect(try await learner.vocabulary().save(older) == .newEntry)
        let entry = try #require(try learner.vocabulary().entries().first)
        #expect(entry.meaning == putUpWith)
        #expect(entry.encounters.map(\.sentence) == [noisy])
    }

    @Test func keepsTheDayTheSentenceWasMet() async throws {
        try await learner.meet(noisy, .putUpWith)
        let lookup = try #require(try learner.history(at: start + 60 * day).groups().first).latest.lookup
        try await LookupCoreTests.vocabulary(in: learner.database, at: start + 60 * day).save(lookup)
        let entry = try #require(try learner.vocabulary().entries().first)
        #expect(entry.encounters.map(\.date) == [start])
        #expect(entry.created == start + 60 * day)
    }

    @Test func marksTheSelectedPlaceWhenMatchingAgain() async throws {
        // The heading is also the start of the text before it.
        let captured = selecting("Bank", in: "Bank holidays\nBank\nFlood plain", at: 1)
        _ = await lookUp(captured, storedAt: learner.database, answering: [answer("bank", "Land beside a river.")], at: start)
        let lookup = try #require(try learner.history().groups().first).latest.lookup
        try SQLiteStore(at: learner.database).addEntry(
            Meaning(expression: "bank", partOfSpeech: "noun", ipa: "", explanation: "A business that lends money."), created: start, encounter: nil
        )
        let transport = FakeTransport([answer("bank", "x", match: "0")])
        #expect(try await learner.vocabulary(over: transport).save(lookup) == .newEntry)
        #expect(try message(transport.requests.first).contains("Passage: Bank holidays [[Bank]] Flood plain"))
    }

    @Test func matchesSensesSavedSinceTheLookup() async throws {
        try await learner.meet("Far off. \(noisy) The end.", .putUpWith)
        try await learner.meet(hot, onDay: 1, answer("put up with", "To tolerate.", "phrasal verb"))
        let items = try #require(try learner.history(at: start + day).groups().first).items
        try await learner.vocabulary().save(items[0].lookup)

        let transport = FakeTransport([answer("put up with", "x", match: "1")])
        let saved = try await learner.vocabulary(over: transport).save(items[1].lookup)
        #expect(saved == .addedSentence(entry: 1, sentences: 2))
        #expect(try message(transport.requests.first).contains("Passage: Far off. She [[put]] up with the noise. The end."))
    }
}

@MainActor @Suite struct DeletingHistory {
    let learner = Learner()

    @Test func ofOneItemAsksAgainHoweverOftenItWasRepeated() async throws {
        for days in 0..<3 { try await learner.meet(noisy, onDay: Double(days), .putUpWith) }
        try await learner.meet(hot, .putUpWith)
        let history = learner.history(at: start + 3 * day)
        let item = try #require(try history.groups().first?.items.first { $0.lookup.sentence == noisy })
        try history.delete(item)

        #expect(try history.groups().first?.items.map(\.lookup.sentence) == [hot])
        #expect(try await learner.meet(noisy, onDay: 3, otherAnswer).answer == .explained(other))
    }

    @Test func ofAGroupLeavesOtherExpressions() async throws {
        try await learner.meet(noisy, .putUpWith)
        try await learner.meet(hot, .putUpWith)
        try await learner.meet("Put it on the table please.", answer("put", "To place something.", "verb"))
        let history = learner.history()
        try history.delete(try #require(try history.groups().first { $0.expression == "put up with" }))
        #expect(try history.groups().map(\.expression) == ["put"])
    }

    @Test func leavesTheVocabularyAlone() async throws {
        try await learner.vocabulary().save(learner.meet(noisy, .putUpWith))
        let before = try learner.vocabulary().entries()
        try learner.history().clear()
        #expect(try learner.history().groups().isEmpty)
        #expect(try learner.vocabulary().entries() == before)
        #expect(before.first?.encounters.count == 1)
    }

    @Test func happensByItselfAfterNinetyDays() async throws {
        try await learner.vocabulary().save(learner.meet(noisy, .putUpWith))
        try await learner.meet(hot, onDay: 1, .putUpWith)
        #expect(try learner.history(at: start + 90 * day).groups().first?.items.count == 2)
        try learner.history(at: start + 90.5 * day).removeExpired()
        #expect(try SQLiteStore(at: learner.database).records().map(\.sentence) == [hot])
        #expect(try learner.vocabulary().entries().first?.encounters.map(\.sentence) == [noisy])
    }

    @Test func keepsAnExpiredAnswerFromBeingReused() async throws {
        try await learner.meet(noisy, .putUpWith)
        #expect(try await learner.meet(noisy, onDay: 91, otherAnswer).answer == .explained(other))
    }

    @Test func tellsAnOpenWindowThatHistoryChanged() async throws {
        let history = learner.history()
        let store = SQLiteStore(at: learner.database)
        let client = ChatClient(transport: FakeTransport([.putUpWith])) { _ in "sk-test" }
        let engine = LookupEngine(capture: FakeCapture(result: .captured(noise)), explainer: client, history: history,
                                  vocabulary: Vocabulary(store: store, explainer: client),
                                  preferences: Preferences(in: FakePreferenceStorage()), now: { start })
        let before = history.changes
        await engine.lookUp { _ in }
        #expect(history.changes > before)
        let afterLookup = history.changes
        _ = try history.groups()
        #expect(history.changes == afterLookup, "reading must not make the window read again")
        try history.clear()
        #expect(history.changes > afterLookup)
    }
}

@MainActor @Suite struct SavePrompt {
    let learner = Learner()

    @Test func appearsFromTheThirdLookupOfAnUnsavedExpression() async throws {
        let lookups = [
            try await learner.meet(noisy, .putUpWith),
            try await learner.meet(hot, .putUpWith),
            try await learner.meet(noisy),
        ]
        #expect(try lookups.map { try learner.vocabulary().status(of: $0) }
            == [.notSaved, .notSaved, .worthSaving(lookups: 3)])
    }

    @Test func staysAwayWhenTheExpressionIsSaved() async throws {
        try await learner.vocabulary().save(learner.meet(noisy, .putUpWith))
        for _ in 0..<3 { try await learner.meet(noisy) }
        let tolerate = answer("put up with", "To let someone stay.", "phrasal verb", match: "0")
        #expect(try await learner.vocabulary().status(of: learner.meet(noisy)) == .saved(sentences: 1))
        #expect(try await learner.vocabulary().status(of: learner.meet(hot, tolerate)) == .notSaved, "another Sense is saved")
    }
}
