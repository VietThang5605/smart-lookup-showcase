import Foundation
import LookupCore
import os

/// Asks the chosen provider's Chat Completions API for an **Explanation**, streamed as structured JSON, and for an
/// **Illustration** or **Translation**, streamed as plain text.
public struct ChatClient: Explainer {
    private let transport: any HTTPTransport
    private let choice: @Sendable () async -> ModelChoice
    private let apiKey: @Sendable (Provider) throws -> String?
    private let patience: Duration?
    private let onUsage: (@Sendable (Usage) -> Void)?

    /// `choice` and `apiKey` are read for each request, so a change in Settings applies at once.
    /// `patience` is the longest wait for more of an answer, by default as long as the model deserves.
    /// `onUsage` is told what each answer used, and asking for that is left out without it.
    public init(
        transport: any HTTPTransport = URLSessionTransport(), choice: @escaping @Sendable () async -> ModelChoice,
        patience: Duration? = nil, onUsage: (@Sendable (Usage) -> Void)? = nil, apiKey: @escaping @Sendable (Provider) throws -> String?
    ) {
        self.transport = transport
        self.choice = choice
        self.patience = patience
        self.onUsage = onUsage
        self.apiKey = apiKey
    }

    public func explain(_ question: Question) -> AsyncThrowingStream<Reply, any Error> {
        stream { try await ask(question, onUpdate: $0) }
    }

    public func help(_ question: AidQuestion) -> AsyncThrowingStream<String, any Error> {
        stream { onUpdate in
            func shown(_ content: String) -> String { content.trimmingCharacters(in: .whitespacesAndNewlines) }
            let answer = shown(try await content(of: { Prompt.body(for: question, to: $0, reportingUsage: $1) }) { partial in
                if !shown(partial).isEmpty { onUpdate(shown(partial)) }
            })
            if answer.isEmpty { throw Self.unreadable("the answer is empty") }
        }
    }

    /// Runs `work` while its updates are read, and cancels it when reading stops.
    private func stream<Update: Sendable>(
        _ work: @escaping @Sendable (_ onUpdate: (Update) -> Void) async throws -> Void
    ) -> AsyncThrowingStream<Update, any Error> {
        AsyncThrowingStream { continuation in
            let asking = Task {
                do {
                    try await work { continuation.yield($0) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: Self.failure(from: error))
                }
            }
            continuation.onTermination = { _ in asking.cancel() }
        }
    }

    /// Checks the stored key by explaining a built-in sentence, which also catches a missing model
    /// or an account without credit. Nil when it works.
    public func testKey() async -> ExplanationFailure? {
        do {
            for try await _ in explain(Question(selection: "put", context: "She put up with the noise.", selectionInContext: 4..<7)) {}
            return nil
        } catch {
            return error as? ExplanationFailure ?? .serviceError
        }
    }

    private func ask(_ question: Question, onUpdate: (Reply) -> Void) async throws {
        var shown: Meaning?
        let content = try await content(of: { Prompt.body(for: question, to: $0, reportingUsage: $1) }) { partial in
            if let meaning = MeaningJSON(partial: partial)?.meaning, meaning != shown {
                shown = meaning
                onUpdate(Reply(meaning: meaning))
            }
        }
        guard let answer = MeaningJSON(complete: content) else { throw Self.unreadable("the answer is not valid JSON") }
        let meaning = answer.meaning
        guard !meaning.expression.isEmpty, !meaning.explanation.isEmpty else { throw Self.unreadable("a field is empty") }
        // The choice is a number in the list that was sent. Anything else is no match.
        let choice = (answer.saved_sense ?? 0) - 1
        let matched = question.savedSenses.indices.contains(choice) ? question.savedSenses[choice].entry : nil
        onUpdate(Reply(meaning: meaning, matchedEntry: matched))
    }

    /// Sends the body made for the chosen model and returns everything the model wrote, reporting it as it grows.
    private func content(of body: (ModelChoice, Bool) -> Data, onUpdate: (String) -> Void) async throws -> String {
        let choice = await choice()
        let key: String?
        do { key = try apiKey(choice.provider) } catch { throw ExplanationFailure.keyUnavailable }
        guard let key, !key.isEmpty else { throw ExplanationFailure.missingKey }

        let patience = patience ?? .seconds(choice.model.thinks ? 40 : 15)
        let clock = ContinuousClock()
        var lastPiece = clock.now
        let response = try await transport.send(request(body(choice, onUsage != nil), to: choice, key: key, patience: patience))
        guard response.status == 200 else {
            var body = ""
            for try await line in response.lines { body += line }
            throw Self.failure(status: response.status, error: ErrorBody(body)?.error)
        }

        var content = ""
        var finishReason: String?
        for try await line in response.lines {
            // Comments that only keep the connection open also keep it from timing out.
            if clock.now - lastPiece > patience { throw ExplanationFailure.timedOut }
            guard line.hasPrefix("data:") else { continue }
            let data = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if data == "[DONE]" { break }
            if let error = ErrorBody(data)?.error { throw Self.failure(status: error.statusCode ?? 500, error: error) }
            // A chunk without choices carries only usage figures.
            guard let chunk = try? JSONDecoder().decode(Chunk.self, from: Data(data.utf8)) else {
                throw Self.unreadable("a chunk is not valid")
            }
            if let usage = chunk.usage { onUsage?(usage.total) }
            guard let choice = chunk.choices.first else { continue }
            if choice.delta?.refusal?.isEmpty == false { throw ExplanationFailure.refused }
            finishReason = choice.finish_reason ?? finishReason
            guard let piece = choice.delta?.content, !piece.isEmpty else { continue }
            lastPiece = clock.now
            content += piece
            onUpdate(content)
        }
        if finishReason == "content_filter" { throw ExplanationFailure.refused }
        // Cancelling ends the loop early, which is not a malformed answer.
        try Task.checkCancellation()
        // DeepSeek and OpenRouter say so when the model broke off.
        if ["error", "insufficient_system_resource", "aborted"].contains(finishReason) { throw ExplanationFailure.serviceError }
        guard finishReason == "stop" else { throw Self.unreadable("finish reason is \(finishReason ?? "missing")") }
        return content
    }

    private static let log = Logger(subsystem: "local.smartlookup.app", category: "ai")

    /// Logs the technical reason only, never the key, the question or the answer.
    private static func unreadable(_ reason: String) -> ExplanationFailure {
        log.error("Unreadable answer: \(reason, privacy: .public)")
        return .unreadableAnswer
    }

    /// The provider's own message is dropped, because it can quote part of the key.
    private static func failure(status: Int, error: ErrorBody.Details?) -> ExplanationFailure {
        let exhausted = ["insufficient_quota", "credit_balance_exhausted"]
        if [error?.code, error?.type].contains(where: { $0.map(exhausted.contains) ?? false }) { return .outOfCredit }
        if ["content_policy_violation", "refusal"].contains(error?.metadata?.error_type) { return .refused }
        let message = error?.message?.lowercased() ?? ""
        return switch status {
        case 401: .invalidKey
        // Gemini has no status of its own for a wrong key, and OpenRouter none for a wrong model.
        case 400 where message.contains("api key"): .invalidKey
        case 400 where message.contains("valid model id"): .modelUnavailable
        case 402: .outOfCredit
        case 403 where error?.status == "PERMISSION_DENIED": .invalidKey
        case 404: .modelUnavailable
        case 429: .rateLimited
        default: .serviceError
        }
    }

    private static func failure(from error: any Error) -> ExplanationFailure {
        switch error {
        case let failure as ExplanationFailure: failure
        case let error as URLError: error.code == .timedOut ? .timedOut : .unreachable
        default: .serviceError
        }
    }

    private func request(_ body: Data, to choice: ModelChoice, key: String, patience: Duration) -> URLRequest {
        var request = URLRequest(url: choice.provider.endpoint)
        // The longest silence to accept, not the longest answer.
        request.timeoutInterval = max(1, patience / .seconds(1))
        request.httpMethod = "POST"
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        return request
    }
}

/// The tokens that one answer is paid for.
public struct Usage: Sendable, Equatable {
    public var inputTokens, outputTokens: Int

    public init(inputTokens: Int, outputTokens: Int) {
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
    }
}

/// One `chat.completion.chunk` event.
private struct Chunk: Decodable {
    struct Choice: Decodable {
        var delta: Delta?
        var finish_reason: String?
    }
    struct Delta: Decodable { var content, refusal: String? }
    struct Tokens: Decodable {
        var prompt_tokens, completion_tokens, total_tokens: Int?

        /// Gemini counts thinking only in the total, though it is paid for as output.
        var total: Usage {
            let input = prompt_tokens ?? 0
            return Usage(inputTokens: input, outputTokens: max(completion_tokens ?? 0, (total_tokens ?? 0) - input))
        }
    }
    var choices: [Choice]
    var usage: Tokens?
}

/// An error response, or an error sent in the middle of a stream.
private struct ErrorBody: Decodable {
    struct Details: Decodable {
        struct Metadata: Decodable { var error_type: String? }
        private enum CodingKeys: CodingKey { case code, type, status, message, metadata }

        /// A word or, at Gemini and OpenRouter, the HTTP status.
        var code: String?
        var statusCode: Int?
        var type, status: String?
        /// Only looked at, never shown or logged, because it can quote part of the key.
        var message: String?
        var metadata: Metadata?

        init(from decoder: any Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            code = try? fields.decode(String.self, forKey: .code)
            statusCode = try? fields.decode(Int.self, forKey: .code)
            type = try? fields.decode(String.self, forKey: .type)
            status = try? fields.decode(String.self, forKey: .status)
            message = try? fields.decode(String.self, forKey: .message)
            metadata = try? fields.decode(Metadata.self, forKey: .metadata)
        }
    }
    var error: Details

    init?(_ json: String) {
        let decoder = JSONDecoder(), data = Data(json.utf8)
        // Gemini puts it in an array.
        guard let body = (try? decoder.decode(Self.self, from: data)) ?? (try? decoder.decode([Self].self, from: data))?.first else { return nil }
        self = body
    }
}

/// The JSON the model is told to write.
private struct MeaningJSON: Decodable {
    var expression, part_of_speech, ipa, explanation: String?
    var saved_sense: Int?

    private enum CodingKeys: CodingKey {
        case expression, part_of_speech, ipa, explanation, saved_sense
    }

    init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        expression = try fields.decodeIfPresent(String.self, forKey: .expression)
        part_of_speech = try fields.decodeIfPresent(String.self, forKey: .part_of_speech)
        ipa = try fields.decodeIfPresent(String.self, forKey: .ipa)
        explanation = try fields.decodeIfPresent(String.self, forKey: .explanation)
        // A choice that is not a whole number must not spoil the Explanation.
        saved_sense = try? fields.decodeIfPresent(Int.self, forKey: .saved_sense)
    }

    init?(_ json: String) {
        guard let answer = try? JSONDecoder().decode(Self.self, from: Data(json.utf8)) else { return nil }
        self = answer
    }

    /// Reads the object even when the model put it in a code block.
    init?(complete content: String) {
        guard let start = content.firstIndex(of: "{"), let end = content.lastIndex(of: "}"), start < end else { return nil }
        self.init(String(content[start...end]))
    }

    /// Reads JSON that is still arriving, by closing the string and object it stops in. Nil when it
    /// stops anywhere else, such as inside a field name; the next piece settles that.
    init?(partial content: String) {
        let json = String(content.drop { $0 != "{" })
        guard let answer = Self(json + "\"}") ?? Self(json + "}") ?? Self(json) else { return nil }
        self = answer
    }

    var meaning: Meaning {
        Meaning(
            expression: expression ?? "",
            partOfSpeech: part_of_speech ?? "",
            ipa: (ipa ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "/[] ")),
            explanation: explanation ?? ""
        )
    }
}
