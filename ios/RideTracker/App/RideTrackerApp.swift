import RideTrackingCore
import SwiftUI

@main
struct RideTrackerApp: App {
    private let environment = AppEnvironment.live()

    var body: some Scene {
        WindowGroup {
            TripTrackingScreen(viewModel: environment.makeTripTrackingViewModel())
        }
    }
}
