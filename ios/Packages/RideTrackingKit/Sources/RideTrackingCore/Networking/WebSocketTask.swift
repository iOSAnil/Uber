import Foundation

/// The slice of `URLSessionWebSocketTask` the GraphQL client needs.
/// Being a protocol lets tests drive the client with a scripted fake socket.
public protocol WebSocketTask: AnyObject {
    func resume()
    func cancel()
    func send(_ text: String, completion: @escaping @Sendable (Error?) -> Void)
    func receive(completion: @escaping @Sendable (Result<String, Error>) -> Void)
}

public protocol WebSocketTaskFactory {
    func makeTask(url: URL, protocols: [String]) -> WebSocketTask
}

public struct URLSessionWebSocketFactory: WebSocketTaskFactory {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func makeTask(url: URL, protocols: [String]) -> WebSocketTask {
        URLSessionWebSocketAdapter(task: session.webSocketTask(with: url, protocols: protocols))
    }
}

private final class URLSessionWebSocketAdapter: WebSocketTask {
    private let task: URLSessionWebSocketTask

    init(task: URLSessionWebSocketTask) {
        self.task = task
    }

    func resume() { task.resume() }
    func cancel() { task.cancel(with: .goingAway, reason: nil) }

    func send(_ text: String, completion: @escaping @Sendable (Error?) -> Void) {
        task.send(.string(text), completionHandler: completion)
    }

    func receive(completion: @escaping @Sendable (Result<String, Error>) -> Void) {
        task.receive { result in
            completion(result.flatMap { message in
                switch message {
                case .string(let text): return .success(text)
                case .data(let data): return .success(String(decoding: data, as: UTF8.self))
                @unknown default: return .failure(URLError(.cannotParseResponse))
                }
            })
        }
    }
}
