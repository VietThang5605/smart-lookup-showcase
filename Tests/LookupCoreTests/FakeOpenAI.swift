import AIClient
import Foundation
import LookupCore
import Store
import Synchronization

/// What OpenAI sends back. The 401 body was recorded from the real API; the others follow
/// OpenAI's published formats (developers.openai.com/api/reference/resources/chat, read 2026-12-15).
struct Response: Sendable {
    var status = 200
    var lines: [String] = []
    /// Thrown after `lines`, as when the connection drops.
    var error: URLError?
    /// Keeps the response open after `lines` until the request is cancelled.
    var hangs = false

    static let putUpWith = stream(
        #"{"expression":"put up"#, #" with","part_of_speech":"phrasal verb","ipa":"/pʊt ʌp wɪð/","expl"#,
        #"anation":"To accept something"#, #" \"annoying\" without complaining."}"#
    )

    /// A complete streamed answer whose content arrives in `pieces`.
    static func stream(_ pieces: String...) -> Response {
        Response(lines: [chunk(["role": "assistant", "content": ""])] + pieces.map { chunk(["content": $0]) }
            + [chunk([:], finish: "stop"), "data: [DONE]"])
    }

    static func chunk(_ delta: [String: String], finish: String? = nil) -> String {
        let delta = String(decoding: try! JSONEncoder().encode(delta), as: UTF8.self)
        return #"data: {"id":"chatcmpl-123","object":"chat.completion.chunk","created":1796000000,"model":"gpt-6-luna","#
            + #""choices":[{"index":0,"delta":\#(delta),"logprobs":null,"finish_reason":\#(finish.map { "\"\($0)\"" } ?? "null")}]}"#
    }

    static func failure(_ status: Int, code: String, type: String = "invalid_request_error") -> Response {
        Response(status: status, lines: [#"{"error": {"message": "Details.", "type": "\#(type)", "code": "\#(code)", "param": null}}"#])
    }
}

/// Stands in for the network: answers each request with the next response and keeps the requests.
final class FakeTransport: HTTPTransport {
    private let state: Mutex<(responses: [Response], requests: [URLRequest])>

    init(_ responses: [Response]) { state = Mutex((responses, [])) }

    var requests: [URLRequest] { state.withLock { $0.requests } }

    func send(_ request: URLRequest) async throws -> HTTPResponse {
        let response = state.withLock {
            $0.requests.append(request)
            return $0.responses.removeFirst()
        }
        return HTTPResponse(status: response.status, lines: AsyncThrowingStream { continuation in
            response.lines.forEach { continuation.yield($0) }
            if !response.hangs { continuation.finish(throwing: response.error) }
        })
    }
}

extension ChatClient {
    /// Asks OpenAI, whose format the responses above have.
    init(transport: any HTTPTransport = FakeTransport([]), apiKey: @escaping @Sendable (Provider) throws -> String?) {
        self.init(transport: transport, choice: { ModelChoice(.openAI) }, apiKey: apiKey)
    }
}

@MainActor
func makeEngine(
    _ responses: [Response], capturing captured: CapturedSelection, key: String? = "sk-test",
    history: any LookupHistoryStore = SQLiteStore(at: temporaryDatabase()),
    vocabulary: any VocabularyStore = SQLiteStore(at: temporaryDatabase()), now: @escaping () -> Date = Date.init,
    preferences: Preferences? = nil
) -> (LookupEngine, FakeTransport) {
    let transport = FakeTransport(responses)
    let client = ChatClient(transport: transport) { _ in key }
    let capture = FakeCapture(result: .captured(captured))
    let vocabulary = Vocabulary(store: vocabulary, explainer: client, now: now)
    let history = LookupHistory(store: history, now: now)
    return (LookupEngine(capture: capture, explainer: client, history: history, vocabulary: vocabulary,
                         preferences: preferences ?? Preferences(in: FakePreferenceStorage()), now: now), transport)
}

/// Where a new real database goes, in a folder that does not exist yet.
func temporaryDatabase() -> URL {
    URL.temporaryDirectory.appending(path: "SmartLookupTests/\(UUID().uuidString)/test.sqlite")
}

/// Everything the popup is told to show, in order.
@MainActor
func updates(of run: (@escaping @MainActor (LookupOutcome) -> Void) async -> Void) async -> [LookupOutcome] {
    var shown: [LookupOutcome] = []
    await run { shown.append($0) }
    return shown
}
