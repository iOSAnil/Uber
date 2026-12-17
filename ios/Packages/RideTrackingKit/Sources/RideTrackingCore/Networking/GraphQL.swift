import Foundation

/// A typed GraphQL operation: the document plus the shape of `data` it returns.
public struct GraphQLOperation<ResponseData: Decodable> {
    public let name: String
    public let document: String
    public let variables: [String: JSONValue]

    public init(name: String, document: String, variables: [String: JSONValue] = [:]) {
        self.name = name
        self.document = document
        self.variables = variables
    }

    var payload: GraphQLRequestPayload {
        GraphQLRequestPayload(operationName: name, query: document, variables: variables)
    }
}

struct GraphQLRequestPayload: Encodable, Equatable {
    let operationName: String
    let query: String
    let variables: [String: JSONValue]
}

/// The standard GraphQL response envelope: `{ data, errors }`.
struct GraphQLResponse<ResponseData: Decodable>: Decodable {
    let data: ResponseData?
    let errors: [GraphQLServerError]?

    func unwrap() throws -> ResponseData {
        if let errors, !errors.isEmpty { throw GraphQLClientError.server(errors) }
        guard let data else { throw GraphQLClientError.emptyResponse }
        return data
    }
}

public struct GraphQLServerError: Decodable, Error, Equatable, Sendable {
    public let message: String
}

public enum GraphQLClientError: Error, LocalizedError, Equatable {
    case transport(String)
    case httpStatus(Int)
    case decoding(String)
    case server([GraphQLServerError])
    case emptyResponse
    case protocolViolation(String)

    public var errorDescription: String? {
        switch self {
        case .transport(let message): return "Network error: \(message)"
        case .httpStatus(let code): return "Server responded with HTTP \(code)"
        case .decoding(let message): return "Unexpected response: \(message)"
        case .server(let errors): return errors.map(\.message).joined(separator: "\n")
        case .emptyResponse: return "The server returned no data"
        case .protocolViolation(let message): return "Protocol error: \(message)"
        }
    }

    static func wrap(_ error: Error) -> GraphQLClientError {
        if let error = error as? GraphQLClientError { return error }
        if error is DecodingError { return .decoding(String(describing: error)) }
        return .transport(error.localizedDescription)
    }
}

/// Minimal JSON value, used for operation variables.
public enum JSONValue: Codable, Hashable, Sendable {
    case string(String), number(Double), bool(Bool), object([String: JSONValue]), array([JSONValue]), null

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([JSONValue].self) { self = .array(v) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let v): try c.encode(v)
        case .number(let v): try c.encode(v)
        case .bool(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .null: try c.encodeNil()
        }
    }
}

extension JSONValue: ExpressibleByStringLiteral {
    public init(stringLiteral value: String) { self = .string(value) }
}

public extension JSONDecoder {
    /// Decoder matching the backend's conventions (ISO-8601 dates, with or
    /// without fractional seconds of any precision).
    static var graphQL: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let raw = try decoder.singleValueContainer().decode(String.self)
            if let date = ISO8601.parse(raw) { return date }
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath,
                                                    debugDescription: "Invalid ISO-8601 date: \(raw)"))
        }
        return decoder
    }
}

enum ISO8601 {
    static func parse(_ raw: String) -> Date? {
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        if let date = withFraction.date(from: raw) ?? plain.date(from: raw) { return date }
        // Python emits microseconds ("…:05.123456+00:00"); normalise to millis.
        guard let dot = raw.firstIndex(of: "."),
              let zone = raw[dot...].firstIndex(where: { $0 == "+" || $0 == "-" || $0 == "Z" }) else { return nil }
        let fraction = raw[raw.index(after: dot)..<zone].prefix(3)
        return withFraction.date(from: raw[..<dot] + "." + fraction + raw[zone...])
    }
}
