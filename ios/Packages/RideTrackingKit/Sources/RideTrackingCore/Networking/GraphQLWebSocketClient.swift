import Combine
import Foundation
import os

public enum ConnectionState: Equatable, Sendable {
    case idle
    case connecting
    case connected
    case reconnecting(attempt: Int)
}

/// Exponential backoff with jitter, so a fleet of clients doesn't reconnect
/// in lock-step after a server restart.
public struct ReconnectBackoff {
    public var baseDelay: TimeInterval = 0.5
    public var maxDelay: TimeInterval = 5 // live tracking: keep retries frequent
    public var jitter: () -> Double = { Double.random(in: 0.8...1.2) }

    public init() {}

    public func delay(forAttempt attempt: Int) -> TimeInterval {
        min(maxDelay, baseDelay * pow(2, Double(max(0, attempt - 1)))) * jitter()
    }
}

/// GraphQL subscriptions over the `graphql-transport-ws` protocol.
///
/// - Connects lazily on the first subscription and disconnects after the last.
/// - Reconnects with backoff and re-subscribes everything that is still active,
///   so a network blip is invisible to subscribers. (The backend replays the
///   current state on subscribe, and consumers dedupe by sequence number.)
/// - Sends keep-alive pings so dead connections are noticed quickly.
///
/// All mutable state is confined to `queue`.
public final class GraphQLWebSocketClient: @unchecked Sendable {
    public struct Configuration {
        public var url: URL
        public var ackTimeout: TimeInterval = 10
        public var keepAliveInterval: TimeInterval = 15
        public var backoff = ReconnectBackoff()

        public init(url: URL) { self.url = url }
    }

    private struct ActiveSubscription {
        let subscribeMessage: String
        let subject: PassthroughSubject<Data, GraphQLClientError>
    }

    private let config: Configuration
    private let factory: WebSocketTaskFactory
    private let queue: DispatchQueue
    private let log = Logger(subsystem: "RideTrackingCore", category: "GraphQLWebSocket")

    private var socket: WebSocketTask?
    /// Bumped whenever a socket is replaced, so callbacks from old sockets are ignored.
    private var generation = 0
    private var acknowledged = false
    private var subscriptions: [String: ActiveSubscription] = [:]
    private var reconnectAttempt = 0
    private var pendingReconnect: DispatchWorkItem?
    private let state = CurrentValueSubject<ConnectionState, Never>(.idle)

    public init(configuration: Configuration,
                factory: WebSocketTaskFactory = URLSessionWebSocketFactory(),
                queue: DispatchQueue = DispatchQueue(label: "graphql.websocket")) {
        self.config = configuration
        self.factory = factory
        self.queue = queue
    }

    public var connectionState: AnyPublisher<ConnectionState, Never> {
        state.removeDuplicates().eraseToAnyPublisher()
    }

    public func subscribe<ResponseData: Decodable>(
        _ operation: GraphQLOperation<ResponseData>,
        decoder: JSONDecoder = .graphQL
    ) -> AnyPublisher<ResponseData, GraphQLClientError> {
        Deferred { [weak self] () -> AnyPublisher<Data, GraphQLClientError> in
            guard let self else { return Empty().eraseToAnyPublisher() }
            let id = UUID().uuidString
            let subject = PassthroughSubject<Data, GraphQLClientError>()
            let message: String
            do {
                message = try GraphQLTransportWS.ClientMessage
                    .subscribe(id: id, payload: operation.payload).encoded()
            } catch {
                return Fail(error: .wrap(error)).eraseToAnyPublisher()
            }
            self.queue.async { self.register(id: id, subscription: .init(subscribeMessage: message, subject: subject)) }
            return subject
                .handleEvents(receiveCancel: { [weak self] in
                    self?.queue.async { self?.unregister(id: id) }
                })
                .eraseToAnyPublisher()
        }
        .tryMap { try decoder.decode(GraphQLResponse<ResponseData>.self, from: $0).unwrap() }
        .mapError(GraphQLClientError.wrap)
        .eraseToAnyPublisher()
    }

    // MARK: - Subscription bookkeeping (on `queue`)

    private func register(id: String, subscription: ActiveSubscription) {
        subscriptions[id] = subscription
        if acknowledged {
            send(subscription.subscribeMessage)
        } else {
            connectIfNeeded()
        }
    }

    private func unregister(id: String) {
        guard subscriptions.removeValue(forKey: id) != nil else { return }
        if acknowledged, let complete = try? GraphQLTransportWS.ClientMessage.complete(id: id).encoded() {
            send(complete)
        }
        disconnectIfUnused()
    }

    // MARK: - Connection lifecycle (on `queue`)

    private func connectIfNeeded() {
        guard socket == nil, pendingReconnect == nil, !subscriptions.isEmpty else { return }
        generation += 1
        let gen = generation
        state.send(reconnectAttempt == 0 ? .connecting : .reconnecting(attempt: reconnectAttempt))

        let task = factory.makeTask(url: config.url, protocols: [GraphQLTransportWS.subprotocol])
        socket = task
        acknowledged = false
        task.resume()
        send(try? GraphQLTransportWS.ClientMessage.connectionInit.encoded())
        receive(on: gen)

        queue.asyncAfter(deadline: .now() + config.ackTimeout) { [weak self] in
            guard let self, gen == self.generation, !self.acknowledged else { return }
            self.connectionFailed(generation: gen, error: .protocolViolation("connection_ack timed out"))
        }
    }

    private func receive(on gen: Int) {
        socket?.receive { [weak self] result in
            guard let self else { return }
            self.queue.async {
                guard gen == self.generation else { return }
                switch result {
                case .success(let text):
                    self.handle(text, generation: gen)
                    self.receive(on: gen)
                case .failure(let error):
                    self.connectionFailed(generation: gen, error: .wrap(error))
                }
            }
        }
    }

    private func handle(_ text: String, generation gen: Int) {
        let message: GraphQLTransportWS.ServerMessage
        do {
            message = try .parse(text)
        } catch {
            log.error("Dropping unparseable message: \(error.localizedDescription, privacy: .public)")
            return
        }

        switch message {
        case .connectionAck:
            acknowledged = true
            reconnectAttempt = 0
            state.send(.connected)
            subscriptions.values.forEach { send($0.subscribeMessage) }
            scheduleKeepAlive(generation: gen)
        case .next(let id, let payload):
            subscriptions[id]?.subject.send(payload)
        case .error(let id, let errors):
            subscriptions.removeValue(forKey: id)?.subject.send(completion: .failure(.server(errors)))
            disconnectIfUnused()
        case .complete(let id):
            subscriptions.removeValue(forKey: id)?.subject.send(completion: .finished)
            disconnectIfUnused()
        case .ping:
            send(try? GraphQLTransportWS.ClientMessage.pong.encoded())
        case .pong:
            break
        }
    }

    private func connectionFailed(generation gen: Int, error: GraphQLClientError) {
        guard gen == generation else { return }
        log.info("Connection lost: \(error.localizedDescription, privacy: .public)")
        closeSocket()
        guard !subscriptions.isEmpty else {
            state.send(.idle)
            return
        }
        // Live tracking should never give up on its own: retry with capped backoff
        // and let the UI show "reconnecting" in the meantime.
        reconnectAttempt += 1
        state.send(.reconnecting(attempt: reconnectAttempt))
        let work = DispatchWorkItem { [weak self] in
            self?.pendingReconnect = nil
            self?.connectIfNeeded()
        }
        pendingReconnect = work
        queue.asyncAfter(deadline: .now() + config.backoff.delay(forAttempt: reconnectAttempt), execute: work)
    }

    private func scheduleKeepAlive(generation gen: Int) {
        queue.asyncAfter(deadline: .now() + config.keepAliveInterval) { [weak self] in
            guard let self, gen == self.generation, self.acknowledged else { return }
            self.send(try? GraphQLTransportWS.ClientMessage.ping.encoded())
            self.scheduleKeepAlive(generation: gen)
        }
    }

    private func send(_ text: String?) {
        guard let text, let socket else { return }
        let gen = generation
        socket.send(text) { [weak self] error in
            guard let error, let self else { return }
            self.queue.async { self.connectionFailed(generation: gen, error: .wrap(error)) }
        }
    }

    private func disconnectIfUnused() {
        guard subscriptions.isEmpty else { return }
        pendingReconnect?.cancel()
        pendingReconnect = nil
        reconnectAttempt = 0
        closeSocket()
        state.send(.idle)
    }

    private func closeSocket() {
        generation += 1
        acknowledged = false
        socket?.cancel()
        socket = nil
    }
}
