import Foundation
import LookupCore
import Store
import Testing

/// One popup: keeps the lookup as it is shown, as the app does.
@MainActor final class OpenPopup {
    let engine: LookupEngine
    let transport: FakeTransport
    var lookup: Lookup?
    /// Every state of each tab, in order.
    var shown: [Aid: [AidAnswer]] = [:]

    init(_ responses: [Response], capturing captured: CapturedSelection = noise, storedAt database: URL) {
        (engine, transport) = makeEngine(responses, capturing: captured, history: SQLiteStore(at: database))
    }

    func lookUp() async {
        await engine.lookUp { [self] in lookup = $0.lookup }
    }

    func open(_ aid: Aid) async {
        guard let lookup else { return }
        await engine.open(aid, of: lookup) { [self] in update(aid, $0) }
    }

    func retry(_ aid: Aid) async {
        guard let lookup else { return }
        await engine.retry(aid, of: lookup) { [self] in update(aid, $0) }
    }

    private func update(_ aid: Aid, _ answer: AidAnswer) {
        lookup?.aids[aid] = answer
        shown[aid, default: []].append(answer)
    }
}

private let scene = "Loud music plays every night, but you say nothing: you put up with it."
private let picture = Response.stream("Loud music plays every night,", " but you say nothing: you put up with it.")
private let vietnamese = Response.stream("chịu đựng")

@MainActor @Suite(.timeLimit(.minutes(1))) struct Tabs {
    let database = temporaryDatabase()

    @Test func askOnlyWhenFirstOpened() async {
        let popup = OpenPopup([.putUpWith, picture, vietnamese], storedAt: database)
        await popup.lookUp()
        #expect(popup.transport.requests.count == 1)
        #expect(popup.lookup?.aids == [:])

        await popup.open(.illustration)
        #expect(popup.shown[.illustration] == [.loading, .partial("Loud music plays every night,"), .partial(scene), .ready(scene)])
        #expect(popup.transport.requests.count == 2)
        await popup.open(.translation)
        #expect(popup.lookup?.aids == [.illustration: .ready(scene), .translation: .ready("chịu đựng")])

        await popup.open(.illustration)
        await popup.open(.translation)
        #expect(popup.transport.requests.count == 3, "a tab opened again shows what it has")
    }

    @Test func sendTheExpressionWithItsMeaningAndContext() async throws {
        let popup = OpenPopup([.putUpWith, vietnamese], storedAt: database)
        await popup.lookUp()
        await popup.open(.translation)
        #expect(try message(popup.transport.requests.last) == """
            Expression: put up with (phrasal verb)
            Meaning: To accept something "annoying" without complaining.
            Passage: I put it down. She [[put]] up with the noise. It went on.
            """)
    }

    @Test func areStoredWithTheLookupAndReused() async {
        let first = OpenPopup([.putUpWith, picture], storedAt: database)
        await first.lookUp()
        await first.open(.illustration)

        for _ in 0..<2 {
            let again = OpenPopup([], storedAt: database)
            await again.lookUp()
            #expect(again.lookup?.aids == [.illustration: .ready(scene)])
            await again.open(.illustration)
            #expect(again.transport.requests.isEmpty)
        }

        // The other tab was never opened, so it still asks.
        let last = OpenPopup([vietnamese], storedAt: database)
        await last.lookUp()
        await last.open(.translation)
        #expect(last.lookup?.aids[.translation] == .ready("chịu đựng"))
    }

    @Test func failAndRetryOnTheirOwn() async {
        let popup = OpenPopup([.putUpWith, Response(error: URLError(.timedOut)), vietnamese, picture], storedAt: database)
        await popup.lookUp()
        await popup.open(.illustration)
        #expect(popup.lookup?.aids[.illustration] == .failed(.timedOut))
        #expect(popup.lookup?.answer == .explained(putUpWith))
        await popup.open(.translation)
        #expect(popup.lookup?.aids[.translation] == .ready("chịu đựng"))

        await popup.open(.illustration)
        #expect(popup.lookup?.aids[.illustration] == .failed(.timedOut), "only Retry asks again")
        await popup.retry(.illustration)
        #expect(popup.lookup?.aids[.illustration] == .ready(scene))
    }

    @Test func doNotAcceptAnEmptyAnswer() async {
        let popup = OpenPopup([.putUpWith, .stream(" \n")], storedAt: database)
        await popup.lookUp()
        await popup.open(.translation)
        #expect(popup.lookup?.aids[.translation] == .failed(.unreadableAnswer))
    }

    @Test func askNothingBeforeThereIsAnExplanation() async {
        let popup = OpenPopup([.failure(500, code: "server_error")], storedAt: database)
        await popup.lookUp()
        await popup.open(.illustration)
        #expect(popup.lookup?.aids == [:])
        #expect(popup.transport.requests.count == 1)
    }

    @Test func askAgainWhenClosingThePopupStoppedThem() async {
        // The popup comes back when saving failed after it was closed.
        let stuck = Response(lines: [Response.chunk(["content": "Loud"])], hangs: true)
        let popup = OpenPopup([.putUpWith, stuck, picture], storedAt: database)
        await popup.lookUp()
        let opening = Task { await popup.open(.illustration) }
        while popup.shown[.illustration]?.count != 2 { await Task.yield() }
        await popup.open(.illustration)
        #expect(popup.transport.requests.count == 2, "still running")
        popup.engine.cancel()
        await opening.value
        await popup.open(.illustration)
        #expect(popup.lookup?.aids[.illustration] == .ready(scene))
    }

    @Test func stopWhenThePopupCloses() async {
        let stuck = Response(lines: [Response.chunk(["content": "Loud"])], hangs: true)
        let popup = OpenPopup([.putUpWith, stuck, stuck], storedAt: database)
        await popup.lookUp()
        let opening = [Aid.illustration, .translation].map { aid in Task { await popup.open(aid) } }
        while popup.shown.values.joined().count < 4 { await Task.yield() }
        popup.engine.cancel()
        for task in opening { await task.value }
        #expect(popup.lookup?.aids == [.illustration: .partial("Loud"), .translation: .partial("Loud")], "nothing after closing")
    }
}
