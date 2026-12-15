import AIClient
import Foundation
import LookupCore
import Store
import Testing

let noise = CapturedSelection(
    selection: "put",
    passage: Passage(text: "I put it down. She put up with the noise. It went on.", selectionOffset: 19),
    sourceApp: preview
)

let putUpWith = Meaning(
    expression: "put up with", partOfSpeech: "phrasal verb", ipa: "pʊt ʌp wɪð",
    explanation: "To accept something \"annoying\" without complaining."
)

@MainActor @Suite struct Explanations {
    @Test func explainsTheWholeExpressionTheSelectionBelongsTo() async {
        let (engine, _) = makeEngine([.putUpWith], capturing: noise)
        let shown = await updates { await engine.lookUp(onUpdate: $0) }
        #expect(shown.last?.lookup?.answer == .explained(putUpWith))
    }
}

/// What the learner's side of a request says.
func message(_ request: URLRequest?) throws -> String {
    struct Body: Decodable {
        struct Message: Decodable { var role, content: String }
        var messages: [Message]
    }
    let body = try JSONDecoder().decode(Body.self, from: #require(request?.httpBody))
    return try #require(body.messages.last { $0.role == "user" }).content
}

@MainActor @Suite struct WhatIsSent {
    @Test func isOnlyTheSelectionMarkedInItsTrimmedContext() async throws {
        let page = "Far before. I put it down. She put up with the noise. I put it back. Far after."
        let captured = CapturedSelection(
            selection: "put", passage: Passage(text: page, selectionOffset: offset(of: "put", in: page, occurrence: 1)), sourceApp: preview
        )
        let (engine, transport) = makeEngine([.putUpWith], capturing: captured)
        #expect(transport.requests.isEmpty)
        _ = await updates { await engine.lookUp(onUpdate: $0) }
        #expect(transport.requests.count == 1)
        #expect(try message(transport.requests.first)
            == "Selected text: put\nPassage: I put it down. She [[put]] up with the noise. I put it back.")
    }

    @Test func marksTheSelectionInATrimmedContext() async throws {
        let filler = String(repeating: "put ", count: 400)
        let captured = CapturedSelection(
            selection: "put", passage: Passage(text: "\(filler)here put there \(filler)", selectionOffset: filler.count + 5), sourceApp: preview
        )
        let (engine, transport) = makeEngine([.putUpWith], capturing: captured)
        _ = await updates { await engine.lookUp(onUpdate: $0) }
        #expect(try message(transport.requests.first).contains("put here [[put]] there put"))
    }

    @Test func isOnlyTheSelectionWhenThereIsNoContext() async throws {
        let (engine, transport) = makeEngine([.putUpWith], capturing: CapturedSelection(selection: "put", sourceApp: preview))
        _ = await updates { await engine.lookUp(onUpdate: $0) }
        #expect(try message(transport.requests.first) == "Selected text: put")
    }

    @Test func isNothingWhenTheSelectionIsTooLong() async {
        let long = CapturedSelection(selection: "one two three four five six seven eight nine", sourceApp: preview)
        let (engine, transport) = makeEngine([], capturing: long)
        #expect(await updates { await engine.lookUp(onUpdate: $0) } == [.selectionTooLong])
        #expect(transport.requests.isEmpty)
    }
}

extension [LookupOutcome] {
    var answers: [Answer] { compactMap { $0.lookup?.answer } }
}

@MainActor @Suite struct Progress {
    @Test func showsTheLookupBeforeTheAnswerThenTheAnswerAsItArrives() async {
        let (engine, _) = makeEngine([.putUpWith], capturing: noise)
        let shown = await updates { await engine.lookUp(onUpdate: $0) }
        func part(_ expression: String, _ partOfSpeech: String = "", _ ipa: String = "", _ explanation: String = "") -> Answer {
            .partial(Meaning(expression: expression, partOfSpeech: partOfSpeech, ipa: ipa, explanation: explanation))
        }
        #expect(shown.answers == [
            .loading,
            part("put up"),
            part("put up with", "phrasal verb", "pʊt ʌp wɪð", "To accept something"),
            part("put up with", "phrasal verb", "pʊt ʌp wɪð", "To accept something \"annoying\" without complaining."),
            .explained(putUpWith),
        ])
    }
}

@MainActor @Suite struct Failures {
    nonisolated static let responses: [(Response, ExplanationFailure)] = [
        // Recorded from the real API on 2026-12-15.
        (Response(status: 401, lines: [
            "{", #"  "error": {"#,
            #"    "message": "Incorrect API key provided: sk-inval*******-key. You can find your API key at https://platform.openai.com/account/api-keys.","#,
            #"    "type": "invalid_request_error","#, #"    "code": "invalid_api_key","#, #"    "param": null"#, "  },",
            #"  "status": 401"#, "}",
        ]), .invalidKey),
        (.failure(429, code: "credit_balance_exhausted", type: "insufficient_quota"), .outOfCredit),
        (.failure(429, code: "rate_limit_exceeded", type: "requests"), .rateLimited),
        (.failure(404, code: "model_not_found"), .modelUnavailable),
        (.failure(500, code: "server_error"), .serviceError),
        (Response(status: 502, lines: ["<html>Bad gateway</html>"]), .serviceError),
        // Malformed or incomplete answers.
        (Response(lines: ["data: {not json"]), .unreadableAnswer),
        (Response(lines: []), .unreadableAnswer),
        (.stream("I think it means to accept."), .unreadableAnswer),
        (.stream(#"{"expression":"put up with"}"#), .unreadableAnswer),
        (.stream(#"{"expression":"put","part_of_speech":"verb","ipa":"pʊt","explanation":""}"#), .unreadableAnswer),
        (Response(lines: [Response.chunk(["content": #"{"expression":"put","part_of_speech":"verb","ipa":"","explanation":"To"#]),
                          Response.chunk([:], finish: "length"), "data: [DONE]"]), .unreadableAnswer),
        (Response(lines: [Response.chunk(["refusal": "I can't help with that."]),
                          Response.chunk([:], finish: "stop"), "data: [DONE]"]), .refused),
        (Response(lines: [Response.chunk([:], finish: "content_filter"), "data: [DONE]"]), .refused),
        (Response(lines: [#"data: {"error": {"message": "Overloaded.", "type": "server_error", "code": null, "param": null}}"#]), .serviceError),
        // Network trouble, also halfway through an answer.
        (Response(lines: [], error: URLError(.notConnectedToInternet)), .unreachable),
        (Response(lines: [Response.chunk(["content": #"{"expression":"put"#])], error: URLError(.networkConnectionLost)), .unreachable),
        (Response(lines: [], error: URLError(.timedOut)), .timedOut),
    ]

    @Test(arguments: responses.indices) func endInOneFailure(_ index: Int) async {
        let (response, failure) = Self.responses[index]
        let (engine, transport) = makeEngine([response], capturing: noise)
        let shown = await updates { await engine.lookUp(onUpdate: $0) }
        #expect(shown.answers.last == .failed(failure))
        #expect(transport.requests.count == 1, "no automatic retry or fallback")
    }

    @Test func withoutAKeyNothingIsSent() async {
        for key in [nil, ""] {
            let (engine, transport) = makeEngine([], capturing: noise, key: key)
            let shown = await updates { await engine.lookUp(onUpdate: $0) }
            #expect(shown.answers == [.loading, .failed(.missingKey)])
            #expect(transport.requests.isEmpty)
        }
    }

    @Test func anUnreadableKeychainIsReported() async {
        let client = ChatClient(transport: FakeTransport([])) { _ in throw CocoaError(.fileReadNoPermission) }
        let store = SQLiteStore(at: temporaryDatabase())
        let engine = LookupEngine(capture: FakeCapture(result: .captured(noise)), explainer: client, history: LookupHistory(store: store),
                                  vocabulary: Vocabulary(store: store, explainer: client),
                                  preferences: Preferences(in: FakePreferenceStorage()))
        #expect(await updates { await engine.lookUp(onUpdate: $0) }.answers.last == .failed(.keyUnavailable))
    }

    @Test func retryAsksAgainAboutTheSameLookup() async throws {
        let (engine, transport) = makeEngine([Response(error: URLError(.timedOut)), .putUpWith], capturing: noise)
        let failed = try #require(await updates { await engine.lookUp(onUpdate: $0) }.last?.lookup)
        let shown = await updates { await engine.retry(failed, onUpdate: $0) }
        #expect(shown.answers.first == .loading)
        #expect(shown.answers.last == .explained(putUpWith))
        #expect(shown.last?.lookup?.sentence == "She put up with the noise.")
        #expect(transport.requests.map(\.httpBody).first == transport.requests.map(\.httpBody).last)
    }
}

/// Answers captures only when told to, in any order.
@MainActor final class GatedCapture: SelectionCapturing {
    private var waiting: [CheckedContinuation<CaptureResult, Never>?] = []

    func captureSelection(excluding excluded: Set<String>) async -> CaptureResult {
        await withCheckedContinuation { waiting.append($0) }
    }

    func waitForCaptures(_ count: Int) async {
        while waiting.count < count { await Task.yield() }
    }

    func finish(_ index: Int, selecting word: String) async {
        await waitForCaptures(index + 1)
        waiting[index]?.resume(returning: .captured(CapturedSelection(selection: word, sourceApp: preview)))
        waiting[index] = nil
    }
}

@MainActor @Suite(.timeLimit(.minutes(1))) struct NewerLookups {
    /// What the popup shows, across lookups.
    @MainActor final class Screen {
        var shown: [LookupOutcome] = []
        func waitUntil(_ condition: ([LookupOutcome]) -> Bool) async {
            while !condition(shown) { await Task.yield() }
        }
    }

    /// An answer that stops halfway and never ends.
    static let stuck = Response(lines: [Response.chunk(["content": #"{"expression":"old"#])], hangs: true)

    @Test func replaceAnAnswerThatIsStillArriving() async {
        let (engine, _) = makeEngine([Self.stuck, .putUpWith], capturing: noise)
        let screen = Screen()
        let old = Task { await engine.lookUp { screen.shown.append($0) } }
        await screen.waitUntil { $0.answers.count == 2 }
        await engine.lookUp { screen.shown.append($0) }
        await old.value // Ends although its response never does.
        #expect(screen.shown.answers.last == .explained(putUpWith))
        #expect(!screen.shown.answers.contains { if case .failed = $0 { true } else { false } })
    }

    @Test func replaceASelectionThatIsReadLate() async {
        let capture = GatedCapture()
        let transport = FakeTransport([.putUpWith])
        let client = ChatClient(transport: transport) { _ in "sk-test" }, store = SQLiteStore(at: temporaryDatabase())
        let engine = LookupEngine(capture: capture, explainer: client, history: LookupHistory(store: store),
                                  vocabulary: Vocabulary(store: store, explainer: client),
                                  preferences: Preferences(in: FakePreferenceStorage()))
        let screen = Screen()
        let old = Task { await engine.lookUp { screen.shown.append($0) } }
        await capture.waitForCaptures(1)
        let new = Task { await engine.lookUp { screen.shown.append($0) } }
        await capture.finish(1, selecting: "put")
        await new.value
        await capture.finish(0, selecting: "old")
        await old.value
        #expect(Set(screen.shown.compactMap { $0.lookup?.selection }) == ["put"])
        #expect(transport.requests.count == 1)
    }

    @Test func nothingIsShownAfterCancelling() async {
        let (engine, _) = makeEngine([Self.stuck], capturing: noise)
        let screen = Screen()
        let running = Task { await engine.lookUp { screen.shown.append($0) } }
        await screen.waitUntil { $0.answers.count == 2 }
        engine.cancel()
        await running.value
        #expect(screen.shown.count == 2)
    }
}

@MainActor @Suite struct TestingAKey {
    @Test func reportsWhetherTheKeyCanExplainSomething() async {
        let transport = FakeTransport([.putUpWith, .failure(401, code: "invalid_api_key")])
        let client = ChatClient(transport: transport) { _ in "sk-test" }
        #expect(await client.testKey() == nil)
        #expect(await client.testKey() == .invalidKey)
        #expect(transport.requests.first?.value(forHTTPHeaderField: "Authorization") == "Bearer sk-test")
    }
}
