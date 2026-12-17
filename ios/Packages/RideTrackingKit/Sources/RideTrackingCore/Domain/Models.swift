import Foundation

/// Domain models. They mirror the GraphQL schema's field names, so they are
/// decoded straight from responses with no separate DTO layer.

public enum TripStatus: String, Codable, Sendable, CaseIterable {
    case driverEnRoute = "DRIVER_EN_ROUTE"
    case driverArriving = "DRIVER_ARRIVING"
    case driverArrived = "DRIVER_ARRIVED"
    case onTrip = "ON_TRIP"
    case completed = "COMPLETED"
    case cancelled = "CANCELLED"

    public var isTerminal: Bool { self == .completed || self == .cancelled }
    public var isBeforePickup: Bool { self == .driverEnRoute || self == .driverArriving || self == .driverArrived }
}

public enum RouteLeg: String, Codable, Sendable {
    case toPickup = "TO_PICKUP"
    case toDropoff = "TO_DROPOFF"
}

public struct Coordinate: Codable, Hashable, Sendable {
    public var latitude: Double
    public var longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }
}

public struct Place: Codable, Hashable, Sendable {
    public let name: String
    public let address: String
    public let coordinate: Coordinate
}

public struct Driver: Codable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let rating: Double
    public let totalTrips: Int
    public let phoneMasked: String
}

public struct Vehicle: Codable, Hashable, Sendable {
    public let plate: String
    public let makeModel: String
    public let color: String
    public let category: String
}

public struct DriverLocation: Codable, Hashable, Sendable {
    public let latitude: Double
    public let longitude: Double
    /// Degrees clockwise from true north.
    public let heading: Double

    public var coordinate: Coordinate { Coordinate(latitude: latitude, longitude: longitude) }
}

public struct TripUpdate: Codable, Hashable, Sendable {
    public let tripId: String
    /// Monotonic per trip. Anything at or below the last applied value is stale.
    public let sequence: Int
    public let status: TripStatus
    public let leg: RouteLeg
    public let driverLocation: DriverLocation
    public let routeProgressMeters: Double
    public let remainingDistanceMeters: Double
    public let etaSeconds: Int
    public let occurredAt: Date
    public let message: String?
}

public struct Trip: Codable, Hashable, Sendable {
    public let id: String
    public let pin: String
    public let status: TripStatus
    public let paymentMethod: String
    public let pickup: Place
    public let dropoff: Place
    public let driver: Driver
    public let vehicle: Vehicle
    /// Google encoded polylines (precision 5).
    public let pickupRoute: String
    public let dropoffRoute: String
    public let latestUpdate: TripUpdate?
}
