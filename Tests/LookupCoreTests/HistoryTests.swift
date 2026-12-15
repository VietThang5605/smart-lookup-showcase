import Foundation
import LookupCore
import Store
import Testing

func selecting(_ selection: String, in page: String?, at occurrence: Int = 0) -> CapturedSelection {
    let passage = page.map { Passage(text: $0, selectionOffset: offset(of: selection, in: $0, occurrence: occurrence)) }
    return CapturedSelection(selection: selection, passage: passage, sourceApp: preview)
}

/// Looks up `captured` in a new engine and database connection, as after a restart.
/// Reports the last thing shown and how many requests were sent.
@MainActor
func lookUp(
    _ captured: CapturedSelection, storedAt database: URL, answering responses: [Response] = [], at date: Date = .now
) async -> (last: Answer?, requests: Int) {
    let (engine, transport) = makeEngine(responses, capturing: captured, key: responses.isEmpty ? nil : "sk-test",
                                         history: SQLiteStore(at: database), now: { date })
    let shown = await updates { await engine.lookUp(onUpdate: $0) }
    return (shown.answers.last, transport.requests.count)
}

extension SQLiteStore {
    func records() throws -> [LookupRecord] { try lookups().map(\.record) }
}

let otherAnswer = Response.stream(#"{"expression":"other","part_of_speech":"noun","ipa":"ˈʌðɚ","explanation":"Another answer."}"#)
let other = Meaning(expression: "other", partOfSpeech: "noun", ipa: "ˈʌðɚ", explanation: "Another answer.")

@MainActor @Suite struct Recording {
    @Test func keepsEverythingAboutACompletedLookup() async throws {
        let database = temporaryDatabase()
        let date = Date(timeIntervalSince1970: 1_796_000_000.5)
        _ = await lookUp(noise, storedAt: database, answering: [.putUpWith], at: date)
        #expect(try SQLiteStore(at: database).records() == [LookupRecord(
            selection: "put", selectionStart: 4,
            sentence: "She put up with the noise.",
            context: "I put it down. She put up with the noise. It went on.", selectionInContext: 19..<22,
            sourceApp: preview, level: .b1, meaning: putUpWith, matchedEntry: nil, comparedWith: nil, date: date
        )])
    }
}

@MainActor @Suite struct Reuse {
    @Test func answersTheSameSelectionInTheSameSentenceWithoutARequest() async throws {
        let database = temporaryDatabase()
        _ = await lookUp(noise, storedAt: database, answering: [.putUpWith])
        // No key and no response: only the stored answer can be shown.
        let (engine, transport) = makeEngine([], capturing: noise, key: nil, history: SQLiteStore(at: database))
        let shown = await updates { await engine.lookUp(onUpdate: $0) }
        #expect(shown.answers == [.explained(putUpWith)], "shown at once, without a loading state")
        #expect(transport.requests.isEmpty)
        #expect(try SQLiteStore(at: database).records().count == 2, "a repeated Lookup is recorded too")
    }
}

@MainActor @Suite struct NoReuse {
    /// Looks up `first`, then `second`, and expects `second` to be asked about.
    func expectNewRequest(_ first: CapturedSelection, then second: CapturedSelection) async {
        let database = temporaryDatabase()
        _ = await lookUp(first, storedAt: database, answering: [.putUpWith])
        let (last, requests) = await lookUp(second, storedAt: database, answering: [otherAnswer])
        #expect(last == .explained(other))
        #expect(requests == 1)
    }

    @Test func forTheSameWordInADifferentSentence() async {
        await expectNewRequest(selecting("put", in: "She put up with it."), then: selecting("put", in: "She put it down."))
    }

    @Test func forAnotherOccurrenceInTheSameSentence() async {
        let page = "She put her bag down and put up with the noise."
        await expectNewRequest(selecting("put", in: page, at: 0), then: selecting("put", in: page, at: 1))
    }

    @Test func ofALookupWithoutContextForOneWithContext() async {
        await expectNewRequest(selecting("put", in: nil), then: selecting("put", in: "She put up with it."))
    }

    @Test func ofALookupWithContextForOneWithout() async {
        await expectNewRequest(selecting("put", in: "She put up with it."), then: selecting("put", in: nil))
    }

    @Test func whenItIsUnclearWhichOccurrenceWasSelected() async {
        // Tagged PDFs give both occurrences the same approximate offset.
        let page = "She put her bag down and put up with the noise."
        let either = CapturedSelection(
            selection: "put", passage: Passage(text: page, selectionOffset: 0, offsetIsExact: false), sourceApp: preview
        )
        await expectNewRequest(either, then: either)
        await expectNewRequest(either, then: selecting("put", in: page, at: 0))
    }

    @Test func forATableCellAmongOtherCells() async {
        // A cell or heading is too short to settle the Sense; the text around it does.
        await expectNewRequest(
            selecting("Bank", in: "River\nBank\nFlood plain"), then: selecting("Bank", in: "Loan\nBank\nInterest rate")
        )
    }

    @Test func ofAFailedLookup() async throws {
        let database = temporaryDatabase()
        let failed = await lookUp(noise, storedAt: database, answering: [.failure(500, code: "server_error")])
        #expect(failed.last == .failed(.serviceError))
        #expect(try SQLiteStore(at: database).records().isEmpty)
        #expect(await lookUp(noise, storedAt: database, answering: [.putUpWith]).last == .explained(putUpWith))
    }
}

extension Reuse {
    @Test func worksWhenTheNeighbouringSentencesDiffer() async {
        let database = temporaryDatabase()
        _ = await lookUp(selecting("put", in: "It was late. She put up with it."), storedAt: database, answering: [.putUpWith])
        let (last, requests) = await lookUp(selecting("put", in: "She put up with it. Then she left."), storedAt: database)
        #expect(last == .explained(putUpWith))
        #expect(requests == 0)
    }

    @Test func worksForTheSameTableCell() async {
        let database = temporaryDatabase(), cell = selecting("Bank", in: "River\nBank\nFlood plain")
        _ = await lookUp(cell, storedAt: database, answering: [.putUpWith])
        #expect(await lookUp(cell, storedAt: database).last == .explained(putUpWith))
    }

    @Test func worksWithAnApproximatePositionWhenTheWordOccursOnce() async {
        let database = temporaryDatabase()
        let page = "Computers hum. She put up with the noise of computing."
        let captured = CapturedSelection(
            selection: "put", passage: Passage(text: page, selectionOffset: 0, offsetIsExact: false), sourceApp: preview
        )
        _ = await lookUp(captured, storedAt: database, answering: [.putUpWith])
        #expect(await lookUp(captured, storedAt: database).last == .explained(putUpWith))
    }

    @Test func worksForARepeatWithoutContext() async {
        let database = temporaryDatabase()
        _ = await lookUp(selecting("put", in: nil), storedAt: database, answering: [.putUpWith])
        #expect(await lookUp(selecting("put", in: nil), storedAt: database).last == .explained(putUpWith))
    }

    @Test func worksAfterASuccessfulRetry() async throws {
        let database = temporaryDatabase()
        let (engine, _) = makeEngine([Response(error: URLError(.timedOut)), .putUpWith], capturing: noise,
                                     history: SQLiteStore(at: database))
        let failed = try #require(await updates { await engine.lookUp(onUpdate: $0) }.last?.lookup)
        await engine.retry(failed) { _ in }
        #expect(await lookUp(noise, storedAt: database).last == .explained(putUpWith))
    }
}

@MainActor @Suite struct Storage {
    @Test func keepsLookupsWhenTheSchemaChanges() async throws {
        let database = temporaryDatabase()
        _ = await lookUp(noise, storedAt: database, answering: [.putUpWith])
        let later = SQLiteStore.schema + ["ALTER TABLE lookups ADD COLUMN note TEXT"]
        let before = try SQLiteStore(at: database).records()
        #expect(try SQLiteStore(at: database, schema: later).records() == before)
        #expect(try SQLiteStore(at: database, schema: later).records() == before, "each step runs once")
    }

    @Test func keepsTheOldSchemaWhenAChangeFails() async throws {
        let database = temporaryDatabase()
        _ = await lookUp(noise, storedAt: database, answering: [.putUpWith])
        let broken = SQLiteStore.schema + ["DROP TABLE lookups", "not SQL"]
        #expect(throws: (any Error).self) { try SQLiteStore(at: database, schema: broken).records() }
        #expect(try SQLiteStore(at: database).records().count == 1)
    }

    @Test func refusesAStepWithMoreThanOneStatement() throws {
        // SQLite would run only the first one and the rest would be lost silently.
        let database = temporaryDatabase()
        let double = SQLiteStore.schema + ["ALTER TABLE lookups ADD COLUMN a TEXT; ALTER TABLE lookups ADD COLUMN b TEXT"]
        #expect(throws: (any Error).self) { try SQLiteStore(at: database, schema: double).records() }
    }

    @Test func isReadableOnlyByThisUser() throws {
        let database = temporaryDatabase()
        _ = try SQLiteStore(at: database).records()
        let attributes = try FileManager.default.attributesOfItem(atPath: database.path(percentEncoded: false))
        #expect(attributes[.posixPermissions] as? Int == 0o600)
    }

    @Test func leavesAFileFromANewerVersionAlone() async throws {
        let database = temporaryDatabase()
        let newer = SQLiteStore.schema + ["ALTER TABLE lookups ADD COLUMN note TEXT"]
        _ = try SQLiteStore(at: database, schema: newer).records()
        #expect(throws: (any Error).self) { try SQLiteStore(at: database).records() }
    }

    @Test func aBrokenDatabaseDoesNotStopLookups() async throws {
        let database = temporaryDatabase()
        try FileManager.default.createDirectory(at: database.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("This is not a database, only some text that is long enough.".utf8).write(to: database)
        let (last, _) = await lookUp(noise, storedAt: database, answering: [.putUpWith])
        #expect(last == .explained(putUpWith))
    }
}
