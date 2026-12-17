import Combine
import XCTest
@testable import RideTrackingCore

final class TransportProtocolTests: XCTestCase {
    func testParsesServerMessages() throws {
        XCTAssertEqual(try GraphQLTransportWS.ServerMessage.parse(#"{"type":"connection_ack"}"#), .connectionAck)
        XCTAssertEqual(try GraphQLTransportWS.ServerMessage.parse(#"{"type":"complete","id":"1"}"#), .complete(id: "1"))
        XCTAssertEqual(try GraphQLTransportWS.ServerMessage.parse(#"{"type":"error","id":"1","payload":[{"message":"boom"}]}"#),
                       .error(id: "1", errors: [GraphQLServerError(message: "boom")]))
        guard case .next(let id, let payload) = try GraphQLTransportWS.ServerMessage.parse(#"{"type":"next","id":"7","payload":{"data":{"x":1}}}"#) else {
            return XCTFail("expected next")
        }
        XCTAssertEqual(id, "7")
        XCTAssertEqual(try JSONSerialization.jsonObject(with: payload) as? NSDictionary, ["data": ["x": 1]])
    }

    func testRejectsMalformedMessages() {
        XCTAssertThrowsError(try GraphQLTransportWS.ServerMessage.parse(#"{"type":"next"}"#))
        XCTAssertThrowsError(try GraphQLTransportWS.ServerMessage.parse(#"{"type":"bogus"}"#))
        XCTAssertThrowsError(try GraphQLTransportWS.ServerMessage.parse("not json"))
    }

    func testEncodesSubscribe() throws {
        let payload = GraphQLRequestPayload(operationName: "Op", query: "subscription { x }", variables: ["id": "1"])
        let text = try GraphQLTransportWS.ClientMessage.subscribe(id: "abc", payload: payload).encoded()
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        XCTAssertEqual(json["type"] as? String, "subscribe")
        XCTAssertEqual(json["id"] as? String, "abc")
        XCTAssertEqual((json["payload"] as? [String: Any])?["operationName"] as? String, "Op")
    }

    func testDecodesPythonMicrosecondTimestamps() throws {
        struct Box: Decodable { let at: Date }
        let box = try JSONDecoder.graphQL.decode(Box.self, from: Data(#"{"at":"2026-12-17T03:42:00.123456+00:00"}"#.utf8))
        XCTAssertEqual(box.at.timeIntervalSince1970, 1_797_478_920.123, accuracy: 0.001)
    }
}

// MARK: - WebSocket client against a scripted fake socket

private final class FakeSocket: WebSocketTask, @unchecked Sendable {
    var sent: [[String: Any]] = []
    private var pendingReceive: (@Sendable (Result<String, Error>) -> Void)?
    var cancelled = false

    func resume() {}
    func cancel() { cancelled = true }
    func send(_ text: String, completion: @escaping @Sendable (Error?) -> Void) {
        sent.append((try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]) ?? [:])
        completion(nil)
    }
    func receive(completion: @escaping @Sendable (Result<String, Error>) -> Void) { pendingReceive = completion }

    func deliver(_ text: String) {
        let callback = pendingReceive
        pendingReceive = nil
        callback?(.success(text))
    }
    func fail() {
        let callback = pendingReceive
        pendingReceive = nil
        callback?(.failure(URLError(.networkConnectionLost)))
    }
    var sentTypes: [String] { sent.compactMap { $0["type"] as? String } }
}

private final class FakeFactory: WebSocketTaskFactory {
    var sockets: [FakeSocket] = []
    func makeTask(url: URL, protocols: [String]) -> WebSocketTask {
        let socket = FakeSocket()
        sockets.append(socket)
        return socket
    }
}

final class GraphQLWebSocketClientTests: XCTestCase {
    struct Payload: Decodable, Equatable { let value: Int }

    private let queue = DispatchQueue(label: "test.ws")
    private func drain() { queue.sync {} }

    private func makeClient(_ factory: FakeFactory) -> GraphQLWebSocketClient {
        var config = GraphQLWebSocketClient.Configuration(url: URL(string: "ws://localhost/graphql")!)
        config.backoff.baseDelay = 0
        config.backoff.jitter = { 1 }
        return GraphQLWebSocketClient(configuration: config, factory: factory, queue: queue)
    }

    func testSubscribesAfterAckDeliversValuesAndResubscribesAfterDrop() throws {
        let factory = FakeFactory()
        let client = makeClient(factory)
        var values: [Int] = []
        var states: [ConnectionState] = []
        let stateSub = client.connectionState.sink { states.append($0) }
        let sub = client.subscribe(GraphQLOperation<Payload>(name: "S", document: "subscription { v }"))
            .sink(receiveCompletion: { _ in }, receiveValue: { values.append($0.value) })
        drain()

        let first = try XCTUnwrap(factory.sockets.first)
        XCTAssertEqual(first.sentTypes, ["connection_init"])
        first.deliver(#"{"type":"connection_ack"}"#); drain()
        XCTAssertEqual(first.sentTypes, ["connection_init", "subscribe"])
        let id = try XCTUnwrap(first.sent.last?["id"] as? String)

        first.deliver(#"{"type":"next","id":"\#(id)","payload":{"data":{"value":1}}}"#); drain()
        XCTAssertEqual(values, [1])

        // Network drops: the client reconnects and re-sends the same subscription.
        first.fail(); drain()
        queue.sync {} // let the zero-delay reconnect run
        drain()
        let second = try XCTUnwrap(factory.sockets.last)
        XCTAssertFalse(first === second)
        second.deliver(#"{"type":"connection_ack"}"#); drain()
        XCTAssertEqual(second.sentTypes, ["connection_init", "subscribe"])
        XCTAssertEqual(second.sent.last?["id"] as? String, id)

        second.deliver(#"{"type":"next","id":"\#(id)","payload":{"data":{"value":2}}}"#); drain()
        XCTAssertEqual(values, [1, 2])
        XCTAssertTrue(states.contains(.reconnecting(attempt: 1)))
        XCTAssertEqual(states.last, .connected)

        // Cancelling the last subscriber completes it server-side and closes the socket.
        sub.cancel(); drain()
        XCTAssertEqual(second.sentTypes.last, "complete")
        XCTAssertTrue(second.cancelled)
        stateSub.cancel()
    }

    func testRespondsToPingAndSurfacesServerErrors() throws {
        let factory = FakeFactory()
        let client = makeClient(factory)
        var failure: GraphQLClientError?
        let sub = client.subscribe(GraphQLOperation<Payload>(name: "S", document: "subscription { v }"))
            .sink(receiveCompletion: { if case .failure(let e) = $0 { failure = e } }, receiveValue: { _ in })
        drain()
        let socket = try XCTUnwrap(factory.sockets.first)
        socket.deliver(#"{"type":"connection_ack"}"#); drain()
        socket.deliver(#"{"type":"ping"}"#); drain()
        XCTAssertEqual(socket.sentTypes.last, "pong")

        let id = try XCTUnwrap(socket.sent.first(where: { $0["type"] as? String == "subscribe" })?["id"] as? String)
        socket.deliver(#"{"type":"error","id":"\#(id)","payload":[{"message":"Trip not found"}]}"#); drain()
        XCTAssertEqual(failure, .server([GraphQLServerError(message: "Trip not found")]))
        sub.cancel()
    }
}
