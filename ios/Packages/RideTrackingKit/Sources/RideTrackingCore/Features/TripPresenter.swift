import Foundation

/// Pure functions that turn domain state into user-facing copy.
/// No state and no side effects, so every string is unit-testable.
public struct TripPresenter {
    public var locale: Locale
    public var timeZone: TimeZone

    public init(locale: Locale = .current, timeZone: TimeZone = .current) {
        self.locale = locale
        self.timeZone = timeZone
    }

    public func headline(status: TripStatus, driverName: String, etaSeconds: Int, now: Date) -> String {
        let name = driverName.components(separatedBy: " ").first?.uppercased() ?? driverName
        switch status {
        case .driverEnRoute:
            return "Pick-up in \(minutes(etaSeconds)) min"
        case .driverArriving:
            return "\(name) is arriving now"
        case .driverArrived:
            return "\(name) has arrived"
        case .onTrip:
            return "Drop-off at \(clockTime(now.addingTimeInterval(TimeInterval(etaSeconds))))"
        case .completed:
            return "You've arrived"
        case .cancelled:
            return "Trip cancelled"
        }
    }

    public func tripDetail(status: TripStatus, trip: Trip) -> String {
        status.isBeforePickup
            ? "Meet at your pick-up spot on \(trip.pickup.name)"
            : "Heading to \(trip.dropoff.name)"
    }

    /// Title for the in-app banner shown when the server attaches a message to an update.
    public func bannerTitle(for status: TripStatus) -> String {
        switch status {
        case .driverEnRoute: return "Trip update"
        case .driverArriving: return "Your driver is arriving"
        case .driverArrived: return "Your driver has arrived"
        case .onTrip: return "Trip verified"
        case .completed: return "Trip completed"
        case .cancelled: return "Trip cancelled"
        }
    }

    func minutes(_ seconds: Int) -> Int {
        max(1, Int((Double(seconds) / 60).rounded(.up)))
    }

    func clockTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        formatter.setLocalizedDateFormatFromTemplate("hmma")
        return formatter.string(from: date)
    }
}
