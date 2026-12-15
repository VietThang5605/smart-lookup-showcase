import AIClient
import Foundation
import LookupCore
import Store
import Testing

/// One **Lookup** through the real AI client with the given model.
@MainActor
func lookUp(with choice: ModelChoice, _ response: Response, savedSenses: Bool = false) async throws -> (answer: Answer?, request: URLRequest) {
    let transport = FakeTransport([response])
    let client = ChatClient(transport: transport, choice: { choice }) { "key-of-\($0.rawValue)" }
    let store = SQLiteStore(at: temporaryDatabase())
    let engine = LookupEngine(capture: FakeCapture(result: .captured(noise)), explainer: client, history: LookupHistory(store: store),
                              vocabulary: Vocabulary(store: store, explainer: client), preferences: Preferences(in: FakePreferenceStorage()))
    let shown = await updates { await engine.lookUp(onUpdate: $0) }
    return (shown.answers.last, try #require(transport.requests.first))
}

extension URLRequest {
    var json: [String: Any] {
        get throws {
            let body = try #require(httpBody)
            return try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        }
    }
}

private func chunk(_ content: String, finish: String = "null", extra: String = "") -> String {
    let content = String(decoding: try! JSONEncoder().encode(content), as: UTF8.self)
    return #"data: {"choices":[{"delta":{"content":\#(content),"role":"assistant"},"finish_reason":\#(finish),"index":0}]\#(extra),"object":"chat.completion.chunk"}"#
}

private let answer = #"{"expression":"put up with","part_of_speech":"phrasal verb","ipa":"/pʊt ʌp wɪð/","explanation":"To accept something \"annoying\" without complaining."}"#

/// Streams in the form each provider documents (read 2026-12-15).
private let streams: [(Provider, Response)] = [
    (.openAI, .putUpWith),
    // Large pieces, and the finish reason on the last one that has text.
    (.gemini, Response(lines: [chunk(String(answer.prefix(60))), chunk(String(answer.dropFirst(60)), finish: #""stop""#), "data: [DONE]"])),
    // The usage figures ride on the last chunk.
    (.deepSeek, Response(lines: [chunk(""), chunk(answer), chunk("", finish: #""stop""#, extra: #","usage":{"prompt_tokens":700,"completion_tokens":60,"total_tokens":760}"#), "data: [DONE]"])),
    // Comments keep the connection open, and some free models wrap the JSON in a code block.
    (.openRouter, Response(lines: [": OPENROUTER PROCESSING", "", chunk("```json\n"), chunk(answer), chunk("\n```", finish: #""stop""#), "data: [DONE]"])),
]

@MainActor @Suite struct EveryProvider {
    @Test func givesTheSameLookup() async throws {
        #expect(streams.map(\.0) == Provider.allCases)
        for (provider, response) in streams {
            #expect(try await lookUp(with: ModelChoice(provider), response).answer == .explained(putUpWith), "\(provider)")
        }
    }

    @Test func isAskedAtItsOwnAddressWithItsOwnKeyAndModel() async throws {
        let expected: [Provider: (String, String)] = [
            .openAI: ("https://api.openai.com/v1/chat/completions", "gpt-6-luna"),
            .gemini: ("https://generativelanguage.googleapis.com/v1beta/openai/chat/completions", "gemini-3.5-flash-lite"),
            .deepSeek: ("https://api.deepseek.com/chat/completions", "deepseek-flash"),
            .openRouter: ("https://openrouter.ai/api/v1/chat/completions", "google/gemma-4-31b-it:free"),
        ]
        for (provider, response) in streams {
            let request = try await lookUp(with: ModelChoice(provider), response).request
            #expect(request.url?.absoluteString == expected[provider]?.0)
            #expect(try request.json["model"] as? String == expected[provider]?.1)
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer key-of-\(provider.rawValue)")
        }
    }

    @Test func getsARequestItUnderstandsForEachOfItsModels() async throws {
        for (provider, response) in streams {
            for model in provider.models {
                let json = try await lookUp(with: ModelChoice(provider, model: model.id), response).request.json
                #expect(json["stream"] as? Bool == true)
                // Only OpenAI documents these.
                #expect((json["store"] as? Bool == false) == (provider == .openAI))
                #expect((json["max_completion_tokens"] != nil) == (provider == .openAI))
                #expect((json["max_tokens"] != nil) == (provider != .openAI))
            }
        }
    }

    /// Thinking would make every lookup slower, so it is off wherever it can be.
    @Test func thinksAsLittleAsItCan() async throws {
        func json(_ provider: Provider, _ model: String) async throws -> [String: Any] {
            try await lookUp(with: ModelChoice(provider, model: model), .putUpWith).request.json
        }
        #expect(try await json(.openAI, "gpt-6-luna")["reasoning_effort"] as? String == "none")
        #expect(try await json(.gemini, "gemini-3.5-flash-lite")["reasoning_effort"] as? String == "minimal")
        let flash = try await json(.gemini, "gemini-3.8-flash")
        #expect(flash["reasoning_effort"] as? String == "low")
        #expect(flash["max_tokens"] as? Int ?? 0 > 2_000, "thinking counts towards the limit")
        #expect(try await json(.deepSeek, "deepseek-flash")["thinking"] as? [String: String] == ["type": "disabled"])
        #expect(try await json(.openRouter, "google/gemma-4-31b-it:free")["reasoning"] as? [String: String] == ["effort": "none"])
    }

    /// DeepSeek and Gemma promise valid JSON but not its fields, so the instructions must name them.
    @Test func isToldTheFieldsWhenItCannotFollowASchema() async throws {
        for provider in [Provider.deepSeek, .openRouter] {
            let request = try await lookUp(with: ModelChoice(provider), .putUpWith).request
            #expect(try request.json["response_format"] as? [String: String] == ["type": "json_object"])
            let text = try instructions(request)
            for field in ["JSON", "expression", "part_of_speech", "ipa", "explanation"] { #expect(text.contains(field)) }
        }
        let format = try await lookUp(with: ModelChoice(.gemini), .putUpWith).request.json["response_format"] as? [String: Any]
        #expect(format?["type"] as? String == "json_schema")
    }

    @Test func canUseAnyOpenRouterModel() async throws {
        let (answer, request) = try await lookUp(with: ModelChoice(.openRouter, model: "some/model:free"), .putUpWith)
        #expect(answer == .explained(putUpWith))
        #expect(try request.json["model"] as? String == "some/model:free")
    }

    nonisolated static let failures: [(Provider, Response, ExplanationFailure)] = [
        // Recorded from the real APIs on 2026-12-15, with a wrong key.
        (.gemini, Response(status: 400, lines: ["[{", #"  "error": {"#, #"    "code": 400,"#, #"    "message": "Please pass a valid API key","#,
                                                #"    "status": "INVALID_ARGUMENT""#, "  }", "}", "]"]), .invalidKey),
        (.deepSeek, Response(status: 401, lines: [#"{"error":{"message":"Authentication Fails, Your api key: bad is invalid","type":"authentication_error","param":null,"code":"authentication_error"}}"#]), .invalidKey),
        (.openRouter, Response(status: 401, lines: [#"{"error":{"message":"Missing Authentication header","code":401}}"#]), .invalidKey),
        // As documented.
        (.gemini, Response(status: 400, lines: [#"[{"error":{"code":400,"message":"Invalid value at 'x'","status":"INVALID_ARGUMENT"}}]"#]), .serviceError),
        (.gemini, Response(status: 403, lines: [#"[{"error":{"code":403,"message":"Denied.","status":"PERMISSION_DENIED"}}]"#]), .invalidKey),
        (.gemini, Response(status: 429, lines: [#"[{"error":{"code":429,"message":"Quota.","status":"RESOURCE_EXHAUSTED"}}]"#]), .rateLimited),
        (.deepSeek, Response(status: 402, lines: [#"{"error":{"message":"Insufficient Balance","code":"invalid_request_error"}}"#]), .outOfCredit),
        (.deepSeek, Response(lines: [chunk("{", finish: #""insufficient_system_resource""#)]), .serviceError),
        // JSON that could not be made is replaced by spaces.
        (.deepSeek, Response(lines: [chunk("    ", finish: #""stop""#)]), .unreadableAnswer),
        (.openRouter, Response(status: 402, lines: [#"{"error":{"message":"Credits.","code":402}}"#]), .outOfCredit),
        (.openRouter, Response(status: 404, lines: [#"{"error":{"message":"No endpoints found.","code":404}}"#]), .modelUnavailable),
        (.openRouter, Response(status: 400, lines: [#"{"error":{"message":"some/model is not a valid model ID","code":400}}"#]), .modelUnavailable),
        (.openRouter, Response(status: 403, lines: [#"{"error":{"message":"Flagged.","code":403,"metadata":{"error_type":"content_policy_violation"}}}"#]), .refused),
        (.openRouter, Response(lines: [chunk("{"), #"data: {"error":{"code":429,"message":"Rate limit exceeded","metadata":{"error_type":"rate_limit_exceeded"}},"choices":[{"index":0,"delta":{"content":""},"finish_reason":"error"}]}"#]), .rateLimited),
    ]

    @Test(arguments: failures.indices) func reportsItsFailures(_ index: Int) async throws {
        let (provider, response, failure) = Self.failures[index]
        let (answer, request) = try await lookUp(with: ModelChoice(provider), response)
        #expect(answer == .failed(failure))
        // Nothing else is asked instead: the transport has no second response.
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer key-of-\(provider.rawValue)")
    }
}

@MainActor @Suite struct Waiting {
    /// Busy providers send comments for minutes, so the connection itself never times out.
    @Test func endsWhenOnlyCommentsArrive() async {
        let comments = Response(lines: [": keep-alive", ": keep-alive"] + Response.putUpWith.lines)
        func test(_ patience: Duration) async -> ExplanationFailure? {
            await ChatClient(transport: FakeTransport([comments]), choice: { ModelChoice(.deepSeek) }, patience: patience) { _ in "key" }.testKey()
        }
        #expect(await test(.zero) == .timedOut)
        #expect(await test(.seconds(60)) == nil)
    }
}

@MainActor @Suite struct ChoosingAModel {
    let storage = FakePreferenceStorage()
    var settings: ModelSettings { ModelSettings(in: storage) }

    @Test func startsWithOpenAI() {
        #expect(settings.choice == ModelChoice(.openAI, model: "gpt-6-luna"))
    }

    @Test func isRememberedForEachProvider() {
        let before = settings
        before.choose(model: "gemini-3.8-flash", for: .gemini)
        before.provider = .openRouter
        before.choose(model: "some/model:free", for: .openRouter)
        #expect(settings.choice == ModelChoice(.openRouter, model: "some/model:free"))
        settings.provider = .gemini
        #expect(settings.choice == ModelChoice(.gemini, model: "gemini-3.8-flash"))
    }

    @Test func fallsBackToTheProvidersFirstModelWhenTheChosenOneIsGone() {
        settings.choose(model: "gemini-1", for: .gemini)
        #expect(settings.model(for: .gemini) == "gemini-3.5-flash-lite")
        settings.choose(model: " some/model:free ", for: .openRouter)
        #expect(settings.model(for: .openRouter) == "some/model:free", "OpenRouter has more models than are listed")
        settings.choose(model: " ", for: .openRouter)
        #expect(settings.model(for: .openRouter) == "google/gemma-4-31b-it:free")
    }

    @Test func doesNotTrustAKeyAfterItFailedUntilItWorks() {
        let settings = settings
        #expect(!settings.hasDoubtfulKey)
        settings.provider = .gemini
        settings.keyWasTested(for: .gemini, works: false)
        settings.choose(model: "gemini-3.8-flash", for: .gemini)
        #expect(settings.hasDoubtfulKey, "another model does not make it right")
        settings.provider = .deepSeek
        #expect(!settings.hasDoubtfulKey)
        settings.provider = .gemini
        #expect(settings.hasDoubtfulKey)
        settings.keyWasTested(for: .gemini, works: true)
        #expect(!settings.hasDoubtfulKey)
    }

    @Test func offersOnlyTheFastCheapModels() {
        #expect(Provider.openAI.models.map(\.id) == ["gpt-6-luna"])
        #expect(Provider.gemini.models.map(\.id) == ["gemini-3.5-flash-lite", "gemini-3.6-flash", "gemini-3.8-flash"])
        #expect(Provider.deepSeek.models.map(\.id) == ["deepseek-flash"])
        // Chosen while it was still offered.
        settings.choose(model: "gpt-6.1-terra", for: .openAI)
        #expect(settings.choice == ModelChoice(.openAI, model: "gpt-6-luna"))
    }

    @Test func warnsAboutGeminiOnce() {
        #expect(Provider.allCases.filter(settings.needsWarning) == [.gemini])
        settings.acceptWarning(for: .gemini)
        #expect(!settings.needsWarning(for: .gemini))
    }

    @Test func appliesToTheNextLookup() async throws {
        let settings = settings, transport = FakeTransport([.putUpWith, .failure(401, code: "bad")])
        let client = ChatClient(transport: transport, choice: { await settings.choice }) { $0.rawValue }
        #expect(await client.testKey() == nil)
        settings.provider = .deepSeek
        #expect(await client.testKey() == .invalidKey)
        #expect(transport.requests.map { $0.url?.host() } == ["api.openai.com", "api.deepseek.com"])
        #expect(settings.provider == .deepSeek, "a failure does not switch back")
    }
}
