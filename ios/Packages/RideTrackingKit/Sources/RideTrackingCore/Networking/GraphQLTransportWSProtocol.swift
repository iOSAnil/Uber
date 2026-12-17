import Foundation

/// Message codec for the `graphql-transport-ws` sub-protocol
/// (https://github.com/enisdenjo/graphql-ws/blob/master/PROTOCOL.md).
/// Kept separate from the socket client so it can be tested on its own.
enum GraphQLTransportWS {
    static let subprotocol = "graphql-transport-ws"

    enum ClientMessage {
        case connectionInit
        case subscribe(id: String, payload: GraphQLRequestPayload)
        case complete(id: String)
        case ping
        case pong

        func encoded() throws -> String {
            let data: Data
            switch self {
            case .connectionInit: data = try JSONEncoder().encode(Envelope(type: "connection_init"))
            case .ping: data = try JSONEncoder().encode(Envelope(type: "ping"))
            case .pong: data = try JSONEncoder().encode(Envelope(type: "pong"))
            case .complete(let id): data = try JSONEncoder().encode(Envelope(type: "complete", id: id))
            case .subscribe(let id, let payload):
                data = try JSONEncoder().encode(SubscribeEnvelope(id: id, payload: payload))
            }
            return String(decoding: data, as: UTF8.self)
        }

        private struct Envelope: Encodable { let type: String; var id: String? = nil }
        private struct SubscribeEnvelope: Encodable {
            let type = "subscribe"
            let id: String
            let payload: GraphQLRequestPayload
        }
    }

    enum ServerMessage: Equatable {
        case connectionAck
        /// `payload` is a raw GraphQL response (`{ data, errors }`); it is decoded
        /// later, by whoever knows the expected type.
        case next(id: String, payload: Data)
        case error(id: String, errors: [GraphQLServerError])
        case complete(id: String)
        case ping
        case pong

        static func parse(_ text: String) throws -> ServerMessage {
            guard let object = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
                  let type = object["type"] as? String else {
                throw GraphQLClientError.protocolViolation("Malformed message")
            }
            func requireID() throws -> String {
                guard let id = object["id"] as? String else {
                    throw GraphQLClientError.protocolViolation("'\(type)' without id")
                }
                return id
            }
            switch type {
            case "connection_ack": return .connectionAck
            case "ping": return .ping
            case "pong": return .pong
            case "complete": return .complete(id: try requireID())
            case "next":
                let payload = try JSONSerialization.data(withJSONObject: object["payload"] ?? [:])
                return .next(id: try requireID(), payload: payload)
            case "error":
                let raw = try JSONSerialization.data(withJSONObject: object["payload"] ?? [])
                let errors = (try? JSONDecoder().decode([GraphQLServerError].self, from: raw))
                    ?? [GraphQLServerError(message: "Subscription failed")]
                return .error(id: try requireID(), errors: errors)
            default:
                throw GraphQLClientError.protocolViolation("Unknown message type '\(type)'")
            }
        }
    }
}
