import Foundation

/// The network edge. Tests replace it with recorded responses.
public protocol HTTPTransport: Sendable {
    /// Returns once the status is known; the body follows line by line.
    func send(_ request: URLRequest) async throws -> HTTPResponse
}

public struct HTTPResponse: Sendable {
    public var status: Int
    public var lines: AsyncThrowingStream<String, any Error>

    public init(status: Int, lines: AsyncThrowingStream<String, any Error>) {
        self.status = status
        self.lines = lines
    }
}

public struct URLSessionTransport: HTTPTransport {
    /// Ephemeral, so nothing the learner reads is written to a cache on disk.
    private let session = URLSession(configuration: .ephemeral)

    public init() {}

    public func send(_ request: URLRequest) async throws -> HTTPResponse {
        let (bytes, response) = try await session.bytes(for: request)
        let lines = AsyncThrowingStream<String, any Error> { continuation in
            let reading = Task {
                do {
                    for try await line in bytes.lines { continuation.yield(line) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in reading.cancel() }
        }
        return HTTPResponse(status: (response as? HTTPURLResponse)?.statusCode ?? 0, lines: lines)
    }
}
