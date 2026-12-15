import AIClient
import Foundation
import LookupCore
import Store
import Testing

/// Completes a **Lookup** as the popup would show it.
@MainActor
func explained(_ captured: CapturedSelection, _ response: Response = .putUpWith, at date: Date = .now) async throws -> Lookup {
    let (engine, _) = makeEngine([response], capturing: captured, now: { date })
    return try #require(await updates { await engine.lookUp(onUpdate: $0) }.last?.lookup)
}

extension CapturedSelection {
    func reading(_ page: String, exactly: Bool) -> CapturedSelection {
        var captured = self
        captured.passage = Passage(text: page, selectionOffset: 0, offsetIsExact: exactly)
        return captured
    }
}

/// `match` is the number of the saved **Sense** the model chooses, as raw JSON.
func answer(_ expression: String, _ explanation: String, _ partOfSpeech: String = "noun", match: String? = nil) -> Response {
    .stream(#"{"expression":"\#(expression)","part_of_speech":"\#(partOfSpeech)","ipa":"x","explanation":"\#(explanation)"\#(match.map { #","saved_sense":\#($0)"# } ?? "")}"#)
}

/// The vocabulary in `database`, over a new connection, as after a restart.
@MainActor
func vocabulary(in database: URL, at date: Date = .now, answering responses: [Response] = []) -> Vocabulary {
    let client = ChatClient(transport: FakeTransport(responses)) { _ in "sk-test" }
    return Vocabulary(store: SQLiteStore(at: database), explainer: client, now: { date })
}

@MainActor @Suite struct Saving {
    let database = temporaryDatabase()
    let date = Date(timeIntervalSince1970: 1_796_000_000)

    @Test func keepsTheExpressionWithTheSentenceItCameFrom() async throws {
        try await vocabulary(in: database, at: date).save(explained(noise, at: date))
        let entries = try vocabulary(in: database).entries()
        #expect(entries.map(\.meaning) == [putUpWith])
        #expect(entries.map(\.created) == [date])
        #expect(entries.first?.encounters == [Encounter(
            sentence: "She put up with the noise.", selection: "put", selectionStart: 4,
            context: "I put it down. She put up with the noise. It went on.", sourceApp: preview, date: date
        )])
    }

    @Test func isTheOnlyWayIntoTheVocabulary() async throws {
        _ = await lookUp(noise, storedAt: database, answering: [.putUpWith])
        #expect(try vocabulary(in: database).entries().isEmpty)
    }

    @Test func twiceChangesNothing() async throws {
        let lookup = try await explained(noise)
        #expect(try vocabulary(in: database).status(of: lookup) == .notSaved)
        try await vocabulary(in: database).save(lookup)
        #expect(try vocabulary(in: database).status(of: lookup) == .saved(sentences: 1))
        try await vocabulary(in: database).save(lookup)
        let entries = try vocabulary(in: database).entries()
        #expect(entries.count == 1)
        #expect(entries.first?.encounters.count == 1)
    }

    /// Saves `first`, then expects `second` to be a new entry or to be saved already.
    func expect(_ second: Lookup, after first: Lookup, isNew: Bool) async throws {
        let vocabulary = vocabulary(in: temporaryDatabase(), answering: [answer("x", "x", match: "0")])
        try await vocabulary.save(first)
        #expect(try vocabulary.status(of: second) == (isNew ? .notSaved : .saved(sentences: 1)))
        try await vocabulary.save(second)
        #expect(try vocabulary.entries().count == (isNew ? 2 : 1))
    }

    @Test func anotherSenseOfATableCellMakesAnotherEntry() async throws {
        let river = try await explained(selecting("Bank", in: "River\nBank\nFlood plain"), answer("bank", "Land by a river."))
        let money = try await explained(selecting("Bank", in: "Loan\nBank\nInterest rate"), answer("bank", "It keeps money."))
        try await expect(money, after: river, isNew: true)
    }

    @Test func anotherOccurrenceInTheSameSentenceMakesAnotherEntry() async throws {
        let page = "The china was made in China last year."
        let cups = try await explained(selecting("china", in: page), answer("china", "Cups and plates."))
        let country = try await explained(selecting("China", in: page), answer("China", "A country in Asia."))
        try await expect(country, after: cups, isNew: true)
    }

    @Test func anotherPartOfTheSameExpressionIsAlreadySaved() async throws {
        let page = "She put up with the noise."
        let put = try await explained(selecting("put", in: page), answer("put up with", "To accept.", "phrasal verb"))
        let up = try await explained(selecting("up", in: page), answer("put up with", "To tolerate.", "verb"))
        try await expect(up, after: put, isNew: false)
    }

    @Test func anUnclearOccurrenceIsSavedOncePerAnswer() async throws {
        let either = CapturedSelection(
            selection: "bank", sourceApp: preview
        ).reading("The bank is on the river bank.", exactly: false)
        let money = try await explained(either, answer("bank", "It keeps money."))
        let river = try await explained(either, answer("bank", "Land by a river."))
        try await expect(money, after: money, isNew: false)
        try await expect(river, after: money, isNew: true)
    }

    @Test func anotherExpressionFromTheSameSentenceMakesAnotherEntry() async throws {
        try await vocabulary(in: database).save(explained(noise))
        let another = selecting("noise", in: "She put up with the noise.")
        try await vocabulary(in: database).save(explained(another, answer("noise", "A loud sound.")))
        #expect(try vocabulary(in: database).entries().count == 2)
    }

    @Test func withoutContextKeepsTheExpressionWithoutAnEncounter() async throws {
        let lookup = try await explained(selecting("put", in: nil))
        try await vocabulary(in: database).save(lookup)
        try await vocabulary(in: database).save(lookup)
        let entries = try vocabulary(in: database).entries()
        #expect(entries.map(\.meaning) == [putUpWith])
        #expect(entries.first?.encounters == [])
        #expect(try vocabulary(in: database).status(of: lookup) == .saved(sentences: 0))
    }

    @Test func doesNothingBeforeThereIsAnExplanation() async throws {
        let failed = try await explained(noise, .failure(500, code: "server_error"))
        try await vocabulary(in: database).save(failed)
        #expect(try vocabulary(in: database).entries().isEmpty)
        #expect(try vocabulary(in: database).status(of: failed) == .notSaved)
    }

    @Test func outlivesTheLookupHistory() async throws {
        _ = await lookUp(noise, storedAt: database, answering: [.putUpWith])
        try await vocabulary(in: database).save(explained(noise))
        let cleared = SQLiteStore(at: database, schema: SQLiteStore.schema + ["DELETE FROM lookups"])
        #expect(try cleared.records().isEmpty)
        #expect(try Vocabulary(store: cleared, explainer: ChatClient { _ in nil }).entries().first?.encounters.count == 1)
    }
}

@MainActor @Suite struct Browsing {
    let database = temporaryDatabase()

    /// Saves three words on three days: river bank, then mitigate, then café.
    func fill() async throws {
        let words: [(CapturedSelection, Response)] = [
            (selecting("bank", in: "We sat on the bank."), answer("bank", "The land beside a river.")),
            (selecting("mitigate", in: "It may mitigate the risk."), answer("mitigate", "To make something less bad.", "verb")),
            (selecting("café", in: "The café was full."), answer("café", "A place to drink coffee.")),
        ]
        for (day, word) in words.enumerated() {
            let date = Date(timeIntervalSince1970: Double(day) * 86_400)
            try await vocabulary(in: database, at: date).save(explained(word.0, word.1))
        }
    }

    func expressions(searching text: String = "", _ order: Vocabulary.Order = .newestFirst) throws -> [String] {
        try vocabulary(in: database).entries(searching: text, order: order).map(\.meaning.expression)
    }

    @Test func sortsByDate() async throws {
        try await fill()
        #expect(try expressions() == ["café", "mitigate", "bank"])
        #expect(try expressions(searching: "", .oldestFirst) == ["bank", "mitigate", "café"])
    }

    @Test func searchesExpressionsExplanationsAndSentences() async throws {
        try await fill()
        #expect(try expressions(searching: "MITI") == ["mitigate"])
        #expect(try expressions(searching: "river") == ["bank"])
        #expect(try expressions(searching: " the risk ") == ["mitigate"])
        #expect(try expressions(searching: "cafe") == ["café"])
        #expect(try expressions(searching: "nothing like it").isEmpty)
    }
}
