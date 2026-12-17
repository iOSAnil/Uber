import Combine
import Foundation

/// What the trip-tracking feature needs from the backend. View models depend on
/// this protocol only, so they can be tested with a fake and the transport can
/// change (e.g. to SSE or gRPC) without touching the UI.
public protocol TripServicing: AnyObject {
    func startDemoTrip() -> AnyPublisher<Trip, Error>
    func cancelTrip(id: String) -> AnyPublisher<Void, Error>
    /// Current state first, then every change; finishes when the trip ends.
    func tripUpdates(tripId: String) -> AnyPublisher<TripUpdate, Error>
    var connectionState: AnyPublisher<ConnectionState, Never> { get }
}

public final class GraphQLTripService: TripServicing {
    private let http: GraphQLHTTPClient
    private let socket: GraphQLWebSocketClient

    public init(http: GraphQLHTTPClient, socket: GraphQLWebSocketClient) {
        self.http = http
        self.socket = socket
    }

    /// Convenience: one endpoint serves HTTP and WebSocket traffic.
    public convenience init(endpoint: URL) {
        var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)!
        components.scheme = components.scheme == "https" ? "wss" : "ws"
        self.init(http: GraphQLHTTPClient(endpoint: endpoint),
                  socket: GraphQLWebSocketClient(configuration: .init(url: components.url!)))
    }

    public var connectionState: AnyPublisher<ConnectionState, Never> { socket.connectionState }

    public func startDemoTrip() -> AnyPublisher<Trip, Error> {
        http.execute(TripOperations.startDemoTrip())
            .map(\.startDemoTrip)
            .mapError { $0 as Error }
            .eraseToAnyPublisher()
    }

    public func cancelTrip(id: String) -> AnyPublisher<Void, Error> {
        http.execute(TripOperations.cancelTrip(id: id))
            .map { _ in () }
            .mapError { $0 as Error }
            .eraseToAnyPublisher()
    }

    public func tripUpdates(tripId: String) -> AnyPublisher<TripUpdate, Error> {
        socket.subscribe(TripOperations.tripUpdates(tripId: tripId))
            .map(\.tripUpdates)
            .mapError { $0 as Error }
            .eraseToAnyPublisher()
    }
}

/// GraphQL documents, kept in one place and built from shared fragments so
/// every operation selects identical fields.
enum TripOperations {
    private static let updateFields = """
    fragment TripUpdateFields on TripUpdate {
      tripId sequence status leg
      driverLocation { latitude longitude heading }
      routeProgressMeters remainingDistanceMeters etaSeconds occurredAt message
    }
    """

    private static let tripFields = """
    fragment TripFields on Trip {
      id pin status paymentMethod pickupRoute dropoffRoute
      pickup { name address coordinate { latitude longitude } }
      dropoff { name address coordinate { latitude longitude } }
      driver { id name rating totalTrips phoneMasked }
      vehicle { plate makeModel color category }
      latestUpdate { ...TripUpdateFields }
    }
    """

    struct StartDemoTripData: Decodable { let startDemoTrip: Trip }
    struct CancelTripData: Decodable { let cancelTrip: Trip? }
    struct TripUpdatesData: Decodable { let tripUpdates: TripUpdate }

    static func startDemoTrip() -> GraphQLOperation<StartDemoTripData> {
        GraphQLOperation(name: "StartDemoTrip", document: """
        mutation StartDemoTrip { startDemoTrip { ...TripFields } }
        \(tripFields)
        \(updateFields)
        """)
    }

    static func cancelTrip(id: String) -> GraphQLOperation<CancelTripData> {
        GraphQLOperation(name: "CancelTrip", document: """
        mutation CancelTrip($id: ID!) { cancelTrip(id: $id) { ...TripFields } }
        \(tripFields)
        \(updateFields)
        """, variables: ["id": .string(id)])
    }

    static func tripUpdates(tripId: String) -> GraphQLOperation<TripUpdatesData> {
        GraphQLOperation(name: "TripUpdates", document: """
        subscription TripUpdates($tripId: ID!) { tripUpdates(tripId: $tripId) { ...TripUpdateFields } }
        \(updateFields)
        """, variables: ["tripId": .string(tripId)])
    }
}
