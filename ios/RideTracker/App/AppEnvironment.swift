import Foundation
import RideTrackingCore

/// Composition root: the one place that picks concrete implementations.
/// Features receive their dependencies through initialisers.
struct AppEnvironment {
    let tripService: TripServicing

    @MainActor
    func makeTripTrackingViewModel() -> TripTrackingViewModel {
        TripTrackingViewModel(service: tripService)
    }

    static func live(bundle: Bundle = .main, processInfo: ProcessInfo = .processInfo) -> AppEnvironment {
        AppEnvironment(tripService: GraphQLTripService(endpoint: apiURL(bundle: bundle, processInfo: processInfo)))
    }

    /// Resolution order: `RIDE_API_URL` launch environment (set it in the scheme
    /// to point at another host), then `RideAPIURL` in Info.plist.
    private static func apiURL(bundle: Bundle, processInfo: ProcessInfo) -> URL {
        let candidates = [
            processInfo.environment["RIDE_API_URL"],
            bundle.object(forInfoDictionaryKey: "RideAPIURL") as? String,
        ]
        for case let value? in candidates {
            if let url = URL(string: value) { return url }
        }
        return URL(string: "http://localhost:8000/graphql")!
    }
}
